import SwiftUI
import UIKit

/// Cache ảnh đại diện từ server trong bộ nhớ (`NSCache`) để cuộn Chat / BXH mượt mà không giật nhấp nháy.
final class RemoteAvatarCache {
    static let shared = RemoteAvatarCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 120
    }

    func image(for urlString: String) -> UIImage? {
        cache.object(forKey: urlString as NSString)
    }

    func store(_ image: UIImage, for urlString: String) {
        cache.setObject(image, forKey: urlString as NSString)
    }
}

private struct CachedRemoteAvatarImage: View {
    let url: URL
    let size: CGFloat
    let fallback: () -> AnyView

    @State private var loadedImage: UIImage? = nil

    init<Fallback: View>(url: URL, size: CGFloat, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.url = url
        self.size = size
        self.fallback = { AnyView(fallback()) }
    }

    var body: some View {
        Group {
            if let img = loadedImage ?? RemoteAvatarCache.shared.image(for: url.absoluteString) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                fallback()
            }
        }
        .task(id: url.absoluteString) {
            let key = url.absoluteString
            if let cached = RemoteAvatarCache.shared.image(for: key) {
                loadedImage = cached
                return
            }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      let uiImage = UIImage(data: data) else {
                    return
                }
                RemoteAvatarCache.shared.store(uiImage, for: key)
                await MainActor.run {
                    loadedImage = uiImage
                }
            } catch {
                // Giữ nguyên avatar chữ cái mặc định nếu mạng lỗi
            }
        }
    }
}

/// Quản lý ảnh đại diện tùy chỉnh theo từng tài khoản (`user_id`) & đồng bộ lên server.
@MainActor
final class CustomAvatarStore: ObservableObject {
    static let shared = CustomAvatarStore()

    @Published private(set) var cachedAvatars: [Int: UIImage] = [:]
    @Published var isSyncing: Bool = false
    @Published var errorMessage: String? = nil

    private let docsDir: URL

    private init() {
        self.docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        // Xóa file cục bộ cũ không gắn user_id (tránh rò avatar giữa các tài khoản)
        let legacyURL = docsDir.appendingPathComponent("totorox_custom_avatar.jpg")
        if FileManager.default.fileExists(atPath: legacyURL.path) {
            try? FileManager.default.removeItem(at: legacyURL)
        }
    }

    private func fileURL(for userId: Int) -> URL {
        docsDir.appendingPathComponent("totorox_custom_avatar_\(userId).jpg")
    }

    func avatarImage(for userId: Int?) -> UIImage? {
        guard let userId, userId > 0 else { return nil }
        if let inMem = cachedAvatars[userId] {
            return inMem
        }
        let url = fileURL(for: userId)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else {
            return nil
        }
        cachedAvatars[userId] = image
        return image
    }

    func clearLocalCache(for userId: Int?) {
        guard let userId, userId > 0 else { return }
        cachedAvatars.removeValue(forKey: userId)
        try? FileManager.default.removeItem(at: fileURL(for: userId))
    }

    func uploadAvatar(data: Data, userId: Int?, token: String, hwid: String) async -> Bool {
        guard let userId, userId > 0, !token.isEmpty else { return false }
        guard let rawImage = UIImage(data: data) else {
            errorMessage = "Không đọc được tệp ảnh."
            return false
        }
        let processed = Self.cropAndResizeSquare(rawImage, targetSide: 256)
        guard let jpeg = processed.jpegData(compressionQuality: 0.85) else {
            errorMessage = "Không nén được ảnh đại diện."
            return false
        }

        isSyncing = true
        errorMessage = nil
        let res = await APIService.shared.uploadCommunityAvatar(
            jpegData: jpeg,
            token: token,
            hwid: hwid
        )
        isSyncing = false

        switch res {
        case .success(let resp):
            try? jpeg.write(to: fileURL(for: userId), options: .atomic)
            cachedAvatars[userId] = processed
            if let urlStr = APIService.shared.userAvatarURL(relativePath: resp.user.avatarUrl)?.absoluteString {
                RemoteAvatarCache.shared.store(processed, for: urlStr)
            }
            return true
        case .failure(let err):
            errorMessage = err.localizedDescription
            return false
        }
    }

    func resetAvatar(userId: Int?, token: String, hwid: String) async -> Bool {
        guard let userId, userId > 0, !token.isEmpty else { return false }
        isSyncing = true
        errorMessage = nil
        let res = await APIService.shared.deleteCommunityAvatar(token: token, hwid: hwid)
        isSyncing = false

        switch res {
        case .success:
            clearLocalCache(for: userId)
            return true
        case .failure(let err):
            errorMessage = err.localizedDescription
            return false
        }
    }

    private static func cropAndResizeSquare(_ image: UIImage, targetSide: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let side = min(size.width, size.height)
        let scale = targetSide / side
        let drawWidth = size.width * scale
        let drawHeight = size.height * scale
        let origin = CGPoint(x: (targetSide - drawWidth) / 2.0, y: (targetSide - drawHeight) / 2.0)

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetSide, height: targetSide), format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: origin, size: CGSize(width: drawWidth, height: drawHeight)))
        }
    }
}

extension Color {
    init(hexString: String, fallback: Color = .accentColor) {
        let cleaned = hexString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            self = fallback
            return
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self = Color(red: r, green: g, blue: b)
    }
}

// MARK: - Modern Jade Xianxia Palette (Đồng bộ với AuroraCommunityPillButton & TotoroxTheme)

enum XianxiaPalette {
    private static func dynamicColor(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    // Dải màu cực quang xanh ngọc khớp nút AuroraCommunityPillButton
    static let deepForest = Color(red: 0.075, green: 0.392, blue: 0.255)   // #136441
    static let emeraldMid = Color(red: 0.114, green: 0.596, blue: 0.388)   // #1D9863
    static let auroraGlow = Color(red: 0.302, green: 0.878, blue: 0.569)   // #4DE091
    static let auroraPale = Color(red: 0.650, green: 0.965, blue: 0.773)   // #A6F6C5

    // Màu Vàng Kim Sa cho Top 1, khung Tiên Phẩm & thẻ đang trang bị
    static let imperialGold = dynamicColor(
        light: UIColor(red: 0.706, green: 0.455, blue: 0.020, alpha: 1.0), // #B47405
        dark: UIColor(red: 0.988, green: 0.788, blue: 0.263, alpha: 1.0)   // #FBC943
    )

    static let imperialGoldSoft = dynamicColor(
        light: UIColor(red: 0.996, green: 0.953, blue: 0.780, alpha: 1.0),
        dark: UIColor(red: 0.255, green: 0.200, blue: 0.055, alpha: 1.0)
    )

    static let silverJade = dynamicColor(
        light: UIColor(red: 0.369, green: 0.416, blue: 0.486, alpha: 1.0),
        dark: UIColor(red: 0.796, green: 0.835, blue: 0.886, alpha: 1.0)
    )

    static let silverJadeSoft = dynamicColor(
        light: UIColor(red: 0.933, green: 0.945, blue: 0.961, alpha: 1.0),
        dark: UIColor(red: 0.180, green: 0.208, blue: 0.251, alpha: 1.0)
    )

    static let bronzeFlame = dynamicColor(
        light: UIColor(red: 0.678, green: 0.345, blue: 0.118, alpha: 1.0),
        dark: UIColor(red: 0.949, green: 0.635, blue: 0.376, alpha: 1.0)
    )

    static let bronzeFlameSoft = dynamicColor(
        light: UIColor(red: 0.984, green: 0.925, blue: 0.867, alpha: 1.0),
        dark: UIColor(red: 0.251, green: 0.145, blue: 0.075, alpha: 1.0)
    )

    // Nền sân khấu tối cho ô trưng bày danh hiệu (giúp hiệu ứng hào quang nổi bật ở cả Light & Dark)
    static let showcaseStageDark = Color(red: 0.059, green: 0.078, blue: 0.114) // #0F141D
    static let showcaseStageDeep = Color(red: 0.035, green: 0.051, blue: 0.078) // #090D14

    static var auroraGradient: LinearGradient {
        LinearGradient(
            colors: [deepForest, emeraldMid, TotoroxTheme.mintAccent],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    static var goldGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.85, green: 0.58, blue: 0.12),
                Color(red: 0.99, green: 0.82, blue: 0.34),
                Color(red: 0.88, green: 0.60, blue: 0.14)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func primaryColor(for frame: TitleFrameInfo?) -> Color {
        guard let frame else { return TotoroxTheme.mintAccent }
        return Color(hexString: frame.primaryColor, fallback: TotoroxTheme.mintAccent)
    }

    static func secondaryColor(for frame: TitleFrameInfo?) -> Color {
        guard let frame else { return auroraGlow }
        let primary = primaryColor(for: frame)
        return Color(hexString: frame.secondaryColor, fallback: primary)
    }
}

/// Avatar người dùng kèm Khung Danh Hiệu (hỗ trợ cả hiệu ứng code tĩnh/động, ảnh PNG từ Admin & ảnh đại diện tùy chỉnh).
struct TitleAvatarFrameView: View {
    let username: String
    let frame: TitleFrameInfo?
    var size: CGFloat = 48
    var showAuraHalo: Bool = true
    var customImage: UIImage? = nil
    var avatarUrl: String? = nil
    var isAnonymous: Bool = false
    var animate: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var spinDegrees: Double = 0
    @State private var pulseActive: Bool = false
    @State private var isVisible: Bool = false

    private var shouldAnimate: Bool {
        animate && isVisible && frame?.isAnimated == true && !reduceMotion
    }

    private var primaryColor: Color {
        XianxiaPalette.primaryColor(for: frame)
    }

    private var secondaryColor: Color {
        XianxiaPalette.secondaryColor(for: frame)
    }

    private var avatarGradient: LinearGradient {
        let palette: [(Color, Color)] = [
            (Color(red: 0.14, green: 0.56, blue: 0.45), Color(red: 0.07, green: 0.34, blue: 0.27)),
            (Color(red: 0.22, green: 0.64, blue: 0.84), Color(red: 0.13, green: 0.39, blue: 0.68)),
            (Color(red: 0.88, green: 0.49, blue: 0.26), Color(red: 0.70, green: 0.24, blue: 0.30)),
            (Color(red: 0.49, green: 0.40, blue: 0.86), Color(red: 0.30, green: 0.21, blue: 0.66)),
            (Color(red: 0.80, green: 0.36, blue: 0.52), Color(red: 0.54, green: 0.20, blue: 0.44)),
        ]
        let hash = abs(username.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        let pair = palette[hash % palette.count]
        return LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var initialText: String {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    var body: some View {
        ZStack {
            // Quầng linh khí mờ phía sau khung
            if showAuraHalo, let frame {
                let haloOpacity = frame.isAnimated
                    ? (pulseActive ? (colorScheme == .dark ? 0.38 : 0.24) : (colorScheme == .dark ? 0.18 : 0.11))
                    : (colorScheme == .dark ? 0.18 : 0.10)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                primaryColor.opacity(haloOpacity),
                                secondaryColor.opacity(haloOpacity * 0.45),
                                .clear
                            ],
                            center: .center,
                            startRadius: size * 0.32,
                            endRadius: size * 0.72
                        )
                    )
                    .frame(width: size + 16, height: size + 16)
            }

            // Avatar tròn bên trong (ưu tiên ẩn danh -> ảnh cục bộ của chính bạn -> ảnh từ server -> chữ cái đầu)
            if isAnonymous {
                if let anonUIImage = UIImage(named: "AnonymousAvatar") {
                    Image(uiImage: anonUIImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                } else {
                    Image(systemName: "eye.slash.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .foregroundStyle(Color.secondary)
                        .clipShape(Circle())
                }
            } else if let customImage {
                Image(uiImage: customImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else if let remoteURL = APIService.shared.userAvatarURL(relativePath: avatarUrl) {
                CachedRemoteAvatarImage(url: remoteURL, size: size) {
                    defaultInitialAvatar
                }
            } else {
                defaultInitialAvatar
            }

            if let frame {
                frameOverlay(for: frame)
            } else {
                Circle()
                    .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 1)
                    .frame(width: size + 2, height: size + 2)
            }
        }
        .frame(width: size + 10, height: size + 10)
        .onAppear {
            isVisible = true
            guard shouldAnimate else { return }
            withAnimation(.linear(duration: 4.6).repeatForever(autoreverses: false)) {
                spinDegrees = 360
            }
            withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                pulseActive = true
            }
        }
        .onDisappear {
            isVisible = false
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                spinDegrees = 0
                pulseActive = false
            }
        }
    }

    private var defaultInitialAvatar: some View {
        Circle()
            .fill(avatarGradient)
            .frame(width: size, height: size)
            .overlay {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.24), .clear],
                            startPoint: .topLeading,
                            endPoint: .center
                        )
                    )
            }
            .overlay {
                Text(initialText)
                    .font(.system(size: size * 0.41, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: Color.black.opacity(0.22), radius: 1.5, x: 0, y: 1)
            }
    }

    @ViewBuilder
    private func frameOverlay(for frame: TitleFrameInfo) -> some View {
        ZStack {
            if frame.hasImage,
               let url = APIService.shared.titleFrameImageURL(relativePath: frame.imageUrl) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(width: size + 10, height: size + 10)
                    default:
                        presetRing(for: frame)
                    }
                }
            } else {
                presetRing(for: frame)
            }

            if !frame.badgeIcon.isEmpty {
                let badgeDim = max(15.5, size * 0.36)
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [primaryColor, secondaryColor],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: badgeDim, height: badgeDim)
                        .overlay(
                            Circle()
                                .strokeBorder(TotoroxTheme.cardBackground, lineWidth: 1.5)
                        )
                        .shadow(color: primaryColor.opacity(0.45), radius: 3, x: 0, y: 1)

                    Image(systemName: frame.badgeIcon)
                        .font(.system(size: max(8, size * 0.19), weight: .bold))
                        .foregroundStyle(Color(hexString: frame.textColor, fallback: .white))
                }
                .offset(x: size * 0.35, y: size * 0.35)
            }
        }
    }

    @ViewBuilder
    private func presetRing(for frame: TitleFrameInfo) -> some View {
        let ringSize = size + 5
        let style = frame.effectStyle.lowercased()

        ZStack {
            // Viền phụ mỏng tạo chiều sâu kiểu ngọc bích / kim sa
            Circle()
                .strokeBorder(primaryColor.opacity(0.32), lineWidth: 0.9)
                .frame(width: ringSize + 3.5, height: ringSize + 3.5)

            if !frame.isAnimated || style == "solid" || style == "gradient" {
                let colors = (style == "solid")
                    ? [primaryColor, primaryColor]
                    : [primaryColor, secondaryColor, primaryColor]
                Circle()
                    .strokeBorder(
                        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 2.7
                    )
                    .frame(width: ringSize, height: ringSize)
            } else if style == "rainbow_spin" {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [.red, .orange, .yellow, XianxiaPalette.auroraGlow, .cyan, .blue, .purple, .red],
                            center: .center,
                            angle: .degrees(spinDegrees)
                        ),
                        lineWidth: 3.1
                    )
                    .frame(width: ringSize, height: ringSize)
                    .shadow(color: primaryColor.opacity(0.45), radius: 5)
            } else if style == "neon_pulse" {
                Circle()
                    .strokeBorder(
                        LinearGradient(colors: [primaryColor, secondaryColor, primaryColor], startPoint: .top, endPoint: .bottom),
                        lineWidth: 2.8
                    )
                    .frame(width: ringSize, height: ringSize)
                    .opacity(pulseActive ? 1.0 : 0.72)
                    .shadow(color: primaryColor.opacity(0.55), radius: 5)
            } else {
                // aurora_green / golden_shimmer / flame_orbit / cyber_frost
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [
                                primaryColor,
                                secondaryColor,
                                Color.white.opacity(0.92),
                                secondaryColor,
                                primaryColor
                            ],
                            center: .center,
                            angle: .degrees(spinDegrees)
                        ),
                        lineWidth: 3.0
                    )
                    .frame(width: ringSize, height: ringSize)
                    .shadow(color: secondaryColor.opacity(0.45), radius: 4)

                // Hạt linh khí xoay quanh vòng khung cho cảm giác tu tiên
                if shouldAnimate {
                    Circle()
                        .fill(Color.white)
                        .frame(width: max(3.5, size * 0.085), height: max(3.5, size * 0.085))
                        .shadow(color: secondaryColor, radius: 3)
                        .offset(y: -(ringSize / 2))
                        .rotationEffect(.degrees(spinDegrees))
                }
            }
        }
    }
}

/// Nhãn danh hiệu dạng "Linh Bài" hiển thị cạnh tên người dùng trong Phòng Chat và BXH.
struct TitleBadgePillView: View {
    let frame: TitleFrameInfo
    var compact: Bool = true
    var animate: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmerPhase: CGFloat = -0.6

    private var primaryColor: Color {
        XianxiaPalette.primaryColor(for: frame)
    }

    private var secondaryColor: Color {
        XianxiaPalette.secondaryColor(for: frame)
    }

    private var textColor: Color {
        Color(hexString: frame.textColor, fallback: .white)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
    }

    var body: some View {
        HStack(spacing: compact ? 3.5 : 5) {
            if !frame.badgeIcon.isEmpty {
                Image(systemName: frame.badgeIcon)
                    .font(.system(size: compact ? 8.5 : 10.5, weight: .bold))
            } else {
                Image(systemName: "sparkle")
                    .font(.system(size: compact ? 7.5 : 9.5, weight: .bold))
            }

            Text(frame.name)
                .font(.system(size: compact ? 10 : 11.5, weight: .bold, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(textColor)
        .shadow(color: Color.black.opacity(0.28), radius: 1, x: 0, y: 0.8)
        .padding(.horizontal, compact ? 7 : 10)
        .padding(.vertical, compact ? 2.5 : 4.5)
        .background {
            ZStack {
                LinearGradient(
                    colors: frame.effectStyle.lowercased() == "solid"
                        ? [primaryColor, primaryColor.opacity(0.86)]
                        : [primaryColor, secondaryColor],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // Lớp bóng kính mảnh phía trên Linh Bài
                LinearGradient(
                    colors: [Color.white.opacity(0.26), .clear],
                    startPoint: .top,
                    endPoint: .center
                )

                // Tia sáng quét ngang cho danh hiệu động
                if animate && frame.isAnimated && !reduceMotion {
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.48), .clear],
                        startPoint: UnitPoint(x: shimmerPhase, y: 0),
                        endPoint: UnitPoint(x: shimmerPhase + 0.42, y: 1)
                    )
                }
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(frame.isAnimated ? 0.65 : 0.34),
                        secondaryColor.opacity(0.55)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.85
            )
        )
        .shadow(
            color: primaryColor.opacity(frame.isAnimated ? 0.32 : 0.16),
            radius: compact ? 3 : 5,
            x: 0,
            y: 1.5
        )
        .onAppear {
            guard animate, frame.isAnimated, !reduceMotion else { return }
            withAnimation(.linear(duration: 2.6).repeatForever(autoreverses: false)) {
                shimmerPhase = 1.35
            }
        }
        .onDisappear {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                shimmerPhase = -0.6
            }
        }
    }
}

// MARK: - Kiến trúc hiệu ứng Danh Hiệu mở rộng (Canvas VFX tràn viền iOS 16+)

enum TitlePlateEffectKind {
    case flame
    case thunder
    case sword
    case aurora
    case golden
    case frost
    case neon
    case rainbow
    case gradient
    case solid

    init(effectStyle: String, isAnimated: Bool) {
        let key = effectStyle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.contains("flame") || key.contains("fire") || key.contains("hoa") {
            self = .flame
        } else if key.contains("thunder") || key.contains("lightning") || key.contains("loi") {
            self = .thunder
        } else if key.contains("sword") || key.contains("kiem") || key.contains("blade") {
            self = .sword
        } else if key.contains("aurora") || key.contains("jade") {
            self = .aurora
        } else if key.contains("gold") || key.contains("imperial") {
            self = .golden
        } else if key.contains("frost") || key.contains("cyber") {
            self = .frost
        } else if key.contains("neon") || key.contains("pulse") {
            self = .neon
        } else if key.contains("rainbow") {
            self = .rainbow
        } else if key == "solid" {
            self = .solid
        } else if isAnimated {
            self = .aurora
        } else {
            self = .gradient
        }
    }

    var hasOverflowEffect: Bool {
        switch self {
        case .flame, .thunder, .sword, .golden, .aurora, .frost, .neon, .rainbow:
            return true
        case .gradient, .solid:
            return false
        }
    }
}

/// Bảng hiển thị Tên Danh Hiệu 1 dòng full-width (không avatar, không Tier).
/// Tối ưu GPU/CPU: lớp nền+viền+chữ rasterize bằng `.drawingGroup()`, không `.repeatForever` @State, không `.blur()` offscreen.
struct TitleNameEffectPlateView: View {
    let frame: TitleFrameInfo
    var isUnlocked: Bool = true
    var height: CGFloat = 56
    var animate: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible: Bool = false

    private var shouldAnimateVFX: Bool {
        animate && isVisible && !reduceMotion && frame.isAnimated
    }

    private var primaryColor: Color {
        XianxiaPalette.primaryColor(for: frame)
    }

    private var secondaryColor: Color {
        XianxiaPalette.secondaryColor(for: frame)
    }

    private var effectKind: TitlePlateEffectKind {
        TitlePlateEffectKind(effectStyle: frame.effectStyle, isAnimated: frame.isAnimated)
    }

    private var plateShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    var body: some View {
        ZStack {
            // LỚP 1 + 2: Nền sân khấu tối + viền + 4 góc cổ phong + Tên danh hiệu (gộp 1 texture GPU qua drawingGroup)
            ZStack {
                plateBackgroundLayer
                    .clipShape(plateShape)
                plateBorderAndTitleLayer
            }
            .drawingGroup()

            // LỚP 3: Lớp VFX TRÀN VIỀN (Canvas nhẹ GPU, tự tạm dừng khi cuộn khỏi màn hình)
            if effectKind.hasOverflowEffect {
                overflowEffectHost
                    .opacity(isUnlocked ? 1.0 : 0.68)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .onAppear {
            isVisible = true
        }
        .onDisappear {
            isVisible = false
        }
    }

    // MARK: - Layer 1: Clipped Stage Background

    private var plateBackgroundLayer: some View {
        ZStack {
            LinearGradient(
                colors: [
                    XianxiaPalette.showcaseStageDark,
                    XianxiaPalette.showcaseStageDeep
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    primaryColor.opacity(isUnlocked ? 0.36 : 0.16),
                    secondaryColor.opacity(isUnlocked ? 0.16 : 0.06),
                    .clear
                ],
                center: .center,
                startRadius: 6,
                endRadius: 170
            )

            if frame.isAnimated {
                LinearGradient(
                    colors: [
                        .clear,
                        secondaryColor.opacity(0.18),
                        Color.white.opacity(0.22),
                        secondaryColor.opacity(0.14),
                        .clear
                    ],
                    startPoint: UnitPoint(x: 0.25, y: 0.0),
                    endPoint: UnitPoint(x: 0.72, y: 1.0)
                )
            }

            LinearGradient(
                colors: [
                    .clear,
                    primaryColor.opacity(isUnlocked ? 0.38 : 0.14),
                    secondaryColor.opacity(isUnlocked ? 0.42 : 0.14),
                    .clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1)
            .offset(y: height * 0.32)
        }
    }

    // MARK: - Layer 2: Border & 1-Line Stylized Title

    private var plateBorderAndTitleLayer: some View {
        ZStack {
            plateShape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            primaryColor.opacity(isUnlocked ? 0.80 : 0.28),
                            secondaryColor.opacity(isUnlocked ? 0.58 : 0.18),
                            primaryColor.opacity(isUnlocked ? 0.80 : 0.28)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    lineWidth: isUnlocked ? 1.15 : 0.85
                )

            GeometryReader { geo in
                cornerOrnaments(in: geo.size)
                    .stroke(primaryColor.opacity(isUnlocked ? 0.65 : 0.24), lineWidth: 1.1)
            }
            .padding(5)
            .allowsHitTesting(false)

            HStack(spacing: 8) {
                if !frame.badgeIcon.isEmpty {
                    Image(systemName: frame.badgeIcon)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.white, secondaryColor],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }

                Text(frame.name)
                    .font(.system(size: 16.5, weight: .heavy, design: .rounded))
                    .tracking(0.45)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, secondaryColor.opacity(0.96), .white],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                if !frame.badgeIcon.isEmpty {
                    Image(systemName: "sparkle")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(secondaryColor.opacity(0.92))
                }
            }
            .padding(.horizontal, 18)
            .opacity(isUnlocked ? 1.0 : 0.72)
        }
    }

    // MARK: - Layer 3: Unclipped Overflow VFX Host

    private var overflowEffectHost: some View {
        let bleedX: CGFloat = 16
        let bleedY: CGFloat = 20
        let animateVFX = shouldAnimateVFX

        return Color.clear.overlay {
            GeometryReader { geo in
                Group {
                    switch effectKind {
                    case .flame:
                        FlameOverflowVFX(
                            primary: primaryColor,
                            secondary: secondaryColor,
                            bleedX: bleedX,
                            bleedY: bleedY,
                            animate: animateVFX
                        )
                    case .thunder:
                        ThunderOverflowVFX(
                            primary: primaryColor,
                            secondary: secondaryColor,
                            bleedX: bleedX,
                            bleedY: bleedY,
                            animate: animateVFX
                        )
                    case .sword:
                        SwordQiOverflowVFX(
                            primary: primaryColor,
                            secondary: secondaryColor,
                            bleedX: bleedX,
                            bleedY: bleedY,
                            animate: animateVFX
                        )
                    case .golden:
                        genericGlowOverflow(
                            colors: [.clear, XianxiaPalette.imperialGold.opacity(0.75), .white.opacity(0.85), XianxiaPalette.imperialGold.opacity(0.75), .clear],
                            bleedY: bleedY
                        )
                    case .aurora:
                        genericGlowOverflow(
                            colors: [.clear, XianxiaPalette.auroraGlow.opacity(0.65), XianxiaPalette.auroraPale.opacity(0.70), .clear],
                            bleedY: bleedY
                        )
                    case .frost, .neon:
                        plateShape
                            .stroke(
                                LinearGradient(
                                    colors: [primaryColor.opacity(0.65), secondaryColor.opacity(0.65)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.8
                            )
                            .padding(.horizontal, bleedX)
                            .padding(.vertical, bleedY)
                    case .rainbow:
                        plateShape
                            .stroke(
                                LinearGradient(
                                    colors: [.orange, .yellow, XianxiaPalette.auroraGlow, .cyan, .purple],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                lineWidth: 2.0
                            )
                            .padding(.horizontal, bleedX)
                            .padding(.vertical, bleedY)
                    case .gradient, .solid:
                        EmptyView()
                    }
                }
                .frame(width: geo.size.width + bleedX * 2, height: geo.size.height + bleedY * 2)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
        }
    }

    private func genericGlowOverflow(colors: [Color], bleedY: CGFloat) -> some View {
        VStack {
            Capsule()
                .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                .frame(height: 3.5)
                .padding(.horizontal, 24)
                .padding(.top, bleedY - 1.5)
            Spacer()
        }
    }

    private func cornerOrnaments(in size: CGSize) -> Path {
        Path { path in
            let w = size.width
            let h = size.height
            let len: CGFloat = 8
            guard w > len * 2, h > len * 2 else { return }

            path.move(to: CGPoint(x: 0, y: len))
            path.addLine(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: len, y: 0))

            path.move(to: CGPoint(x: w - len, y: 0))
            path.addLine(to: CGPoint(x: w, y: 0))
            path.addLine(to: CGPoint(x: w, y: len))

            path.move(to: CGPoint(x: 0, y: h - len))
            path.addLine(to: CGPoint(x: 0, y: h))
            path.addLine(to: CGPoint(x: len, y: h))

            path.move(to: CGPoint(x: w - len, y: h))
            path.addLine(to: CGPoint(x: w, y: h))
            path.addLine(to: CGPoint(x: w, y: h - len))
        }
    }
}

// MARK: - VFX 1: Phần Thiên Hỏa Diễm (Lưỡi lửa bốc tràn viền + Cánh lửa + Tàn lửa)

private struct FlameOverflowVFX: View {
    let primary: Color
    let secondary: Color
    let bleedX: CGFloat
    let bleedY: CGFloat
    let animate: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let blend: GraphicsContext.BlendMode = colorScheme == .dark ? .plusLighter : .normal
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !animate)) { timeline in
            let t = animate
                ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                : 1.25

            Canvas { context, size in
                let plate = CGRect(
                    x: bleedX,
                    y: bleedY,
                    width: max(1, size.width - bleedX * 2),
                    height: max(1, size.height - bleedY * 2)
                )

                // Pass 1: Hào quang lửa ngoài mềm + 2 cánh lửa ôm góc trên (không dùng offscreen blur để tránh đốt GPU)
                context.drawLayer { ctx in
                    ctx.blendMode = blend

                    // Cánh lửa trái & phải ôm sát mép chữ
                    drawFireWing(in: &ctx, plate: plate, isLeft: true, t: t, outer: true)
                    drawFireWing(in: &ctx, plate: plate, isLeft: false, t: t, outer: true)

                    // 5 ngọn lửa uốn lượn bốc vượt qua mép trên
                    let anchors: [CGFloat] = [0.14, 0.32, 0.50, 0.68, 0.86]
                    for (idx, frac) in anchors.enumerated() {
                        let phase = Double(idx) * 1.35
                        let baseX = plate.minX + plate.width * frac
                        let wave = CGFloat(sin(t * 4.2 + phase))
                        let lift = CGFloat(cos(t * 3.1 + phase * 1.4))
                        let tongueW: CGFloat = (idx == 2 ? 38 : 28)
                        let tongueH: CGFloat = (idx == 2 ? 22 : 17) + lift * 4.5
                        let tipX = baseX + wave * 9
                        let tipY = plate.minY - tongueH + 4

                        let path = flameTonguePath(
                            baseCenter: CGPoint(x: baseX, y: plate.minY + 6),
                            width: tongueW,
                            tip: CGPoint(x: tipX, y: tipY),
                            sway: wave * 7
                        )
                        ctx.fill(
                            path,
                            with: .linearGradient(
                                Gradient(colors: [primary.opacity(0.95), secondary.opacity(0.75), .clear]),
                                startPoint: CGPoint(x: baseX, y: plate.minY + 6),
                                endPoint: CGPoint(x: tipX, y: tipY)
                            )
                        )
                    }
                }

                // Pass 2: Lõi lửa trắng-vàng sắc nét bên trong
                context.drawLayer { ctx in
                    ctx.blendMode = blend

                    drawFireWing(in: &ctx, plate: plate, isLeft: true, t: t, outer: false)
                    drawFireWing(in: &ctx, plate: plate, isLeft: false, t: t, outer: false)

                    let coreAnchors: [CGFloat] = [0.22, 0.50, 0.78]
                    for (idx, frac) in coreAnchors.enumerated() {
                        let phase = Double(idx) * 2.1 + 0.6
                        let baseX = plate.minX + plate.width * frac
                        let wave = CGFloat(sin(t * 5.0 + phase))
                        let tipY = plate.minY - (idx == 1 ? 14 : 10) + CGFloat(cos(t * 4.0 + phase)) * 3

                        let path = flameTonguePath(
                            baseCenter: CGPoint(x: baseX, y: plate.minY + 4),
                            width: 15,
                            tip: CGPoint(x: baseX + wave * 5, y: tipY),
                            sway: wave * 4
                        )
                        ctx.fill(
                            path,
                            with: .linearGradient(
                                Gradient(colors: [Color.white.opacity(0.95), secondary.opacity(0.85), .clear]),
                                startPoint: CGPoint(x: baseX, y: plate.minY + 4),
                                endPoint: CGPoint(x: baseX + wave * 5, y: tipY)
                            )
                        )
                    }
                }

                // Pass 3: Tàn lửa bay bốc lên vượt biên trên
                context.drawLayer { ctx in
                    ctx.blendMode = blend
                    for i in 0..<12 {
                        let seed = Double(i) * 0.731
                        let speed = 0.45 + Double(i % 4) * 0.14
                        let progress = (t * speed + seed).truncatingRemainder(dividingBy: 1.0)
                        let startFrac = CGFloat((Double(i) * 0.083 + 0.06).truncatingRemainder(dividingBy: 0.88))
                        let xDrift = CGFloat(sin(t * 3.0 + seed * 8.0)) * 9
                        let x = plate.minX + plate.width * startFrac + xDrift
                        let y = plate.minY + 8 - CGFloat(progress) * (bleedY + 8)
                        let alpha = sin(progress * .pi)
                        let radius = CGFloat(1.3 + (1.0 - progress) * 1.8)

                        let dot = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                        ctx.fill(dot, with: .color((i % 3 == 0 ? Color.white : secondary).opacity(alpha * 0.92)))
                    }
                }
            }
        }
    }

    private func drawFireWing(
        in ctx: inout GraphicsContext,
        plate: CGRect,
        isLeft: Bool,
        t: Double,
        outer: Bool
    ) {
        let flutter = CGFloat(sin(t * 4.5 + (isLeft ? 0 : 1.7))) * 3.5
        let dir: CGFloat = isLeft ? -1 : 1
        let anchorX = isLeft ? plate.minX + 18 : plate.maxX - 18
        let tipX = (isLeft ? plate.minX - 11 : plate.maxX + 11) + dir * abs(flutter * 0.5)
        let tipY = plate.minY - 12 + flutter

        var p = Path()
        p.move(to: CGPoint(x: anchorX, y: plate.maxY - 6))
        p.addQuadCurve(
            to: CGPoint(x: tipX, y: tipY),
            control: CGPoint(x: (isLeft ? plate.minX - 14 : plate.maxX + 14), y: plate.midY)
        )
        p.addQuadCurve(
            to: CGPoint(x: anchorX - dir * (outer ? 26 : 12), y: plate.minY + 4),
            control: CGPoint(x: anchorX + dir * 10, y: plate.minY - 4)
        )
        p.closeSubpath()

        ctx.fill(
            p,
            with: .linearGradient(
                Gradient(colors: outer
                    ? [primary.opacity(0.85), secondary.opacity(0.65), .clear]
                    : [Color.white.opacity(0.85), secondary.opacity(0.75), .clear]
                ),
                startPoint: CGPoint(x: anchorX, y: plate.midY),
                endPoint: CGPoint(x: tipX, y: tipY)
            )
        )
    }

    private func flameTonguePath(baseCenter: CGPoint, width: CGFloat, tip: CGPoint, sway: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: baseCenter.x - width / 2, y: baseCenter.y))
        path.addQuadCurve(
            to: tip,
            control: CGPoint(x: baseCenter.x - width * 0.3 + sway, y: (baseCenter.y + tip.y) * 0.5)
        )
        path.addQuadCurve(
            to: CGPoint(x: baseCenter.x + width / 2, y: baseCenter.y),
            control: CGPoint(x: baseCenter.x + width * 0.3 + sway * 0.7, y: (baseCenter.y + tip.y) * 0.55)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - VFX 2: Cửu Thiên Lôi Kiếp (Tia sét giật khúc tràn viền + Tia lửa điện)

private struct ThunderOverflowVFX: View {
    let primary: Color
    let secondary: Color
    let bleedX: CGFloat
    let bleedY: CGFloat
    let animate: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let blend: GraphicsContext.BlendMode = colorScheme == .dark ? .plusLighter : .normal
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !animate)) { timeline in
            let t = animate
                ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                : 2.0
            // Đổi hình tia sét 10 lần/giây để tạo cảm giác điện giật sắc bén
            let step = Int(t * 10.0)
            let surge = 0.65 + 0.35 * sin(t * 16.0)

            Canvas { context, size in
                let plate = CGRect(
                    x: bleedX,
                    y: bleedY,
                    width: max(1, size.width - bleedX * 2),
                    height: max(1, size.height - bleedY * 2)
                )

                // Tia 1: Sét vắt tràn viền trên
                let topBolt = makeBoltPath(
                    from: CGPoint(x: plate.minX - 6, y: plate.minY + 6),
                    to: CGPoint(x: plate.maxX + 6, y: plate.minY + 4),
                    segments: 11,
                    jitter: 11.5,
                    seed: step &* 31 &+ 7
                )

                // Tia 2: Nhánh sét đánh chéo từ góc trên trái tràn lên cao
                let leftBranch = makeBoltPath(
                    from: CGPoint(x: plate.minX + plate.width * 0.16, y: plate.minY - 15),
                    to: CGPoint(x: plate.minX + plate.width * 0.38, y: plate.minY + 12),
                    segments: 6,
                    jitter: 7.5,
                    seed: step &* 47 &+ 13
                )

                // Tia 3: Sét trượt mép dưới phải
                let bottomBolt = makeBoltPath(
                    from: CGPoint(x: plate.midX - 10, y: plate.maxY - 2),
                    to: CGPoint(x: plate.maxX + 8, y: plate.maxY - 6),
                    segments: 7,
                    jitter: 8.5,
                    seed: step &* 59 &+ 29
                )

                // Pass 1: Vầng điện quang tỏa rộng (layered stroke nhẹ GPU)
                context.drawLayer { ctx in
                    ctx.blendMode = blend

                    let glowStyle = StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .round)
                    ctx.stroke(topBolt, with: .color(primary.opacity(0.45 * surge)), style: glowStyle)
                    ctx.stroke(leftBranch, with: .color(secondary.opacity(0.42 * surge)), style: glowStyle)
                    ctx.stroke(bottomBolt, with: .color(primary.opacity(0.40 * surge)), style: glowStyle)
                }

                // Pass 2: Tia điện trung gian
                context.drawLayer { ctx in
                    ctx.blendMode = blend

                    let midStyle = StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round)
                    ctx.stroke(topBolt, with: .color(secondary.opacity(0.88)), style: midStyle)
                    ctx.stroke(leftBranch, with: .color(secondary.opacity(0.85)), style: midStyle)
                    ctx.stroke(bottomBolt, with: .color(secondary.opacity(0.82)), style: midStyle)
                }

                // Pass 3: Lõi sét trắng chói + tia sao điện
                context.drawLayer { ctx in
                    ctx.blendMode = blend
                    let coreStyle = StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
                    ctx.stroke(topBolt, with: .color(Color.white.opacity(0.96)), style: coreStyle)
                    ctx.stroke(leftBranch, with: .color(Color.white.opacity(0.92)), style: coreStyle)
                    ctx.stroke(bottomBolt, with: .color(Color.white.opacity(0.88)), style: coreStyle)

                    // 4 điểm lóe điện 4 cánh
                    for i in 0..<4 {
                        let s = step &* 19 &+ i &* 97
                        let rx = pseudoRandom(seed: s)
                        let ry = pseudoRandom(seed: s &+ 3)
                        let sparkX = plate.minX + rx * plate.width
                        let sparkY = (i % 2 == 0) ? (plate.minY - 10 + ry * 14) : (plate.maxY - 4 + ry * 10)
                        let arm: CGFloat = 3.5 + pseudoRandom(seed: s &+ 5) * 4.5
                        let star = sparkStarPath(center: CGPoint(x: sparkX, y: sparkY), radius: arm)
                        ctx.fill(star, with: .color(Color.white.opacity(0.9)))
                    }
                }
            }
        }
    }

    private func makeBoltPath(
        from start: CGPoint,
        to end: CGPoint,
        segments: Int,
        jitter: CGFloat,
        seed: Int
    ) -> Path {
        var path = Path()
        path.move(to: start)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max(1, hypot(dx, dy))
        let nx = -dy / length
        let ny = dx / length

        for i in 1..<segments {
            let frac = CGFloat(i) / CGFloat(segments)
            let offset = (pseudoRandom(seed: seed &+ i &* 17) - 0.5) * 2.0 * jitter
            let px = start.x + dx * frac + nx * offset
            let py = start.y + dy * frac + ny * offset
            path.addLine(to: CGPoint(x: px, y: py))
        }
        path.addLine(to: end)
        return path
    }

    private func sparkStarPath(center: CGPoint, radius: CGFloat) -> Path {
        let inner = radius * 0.22
        var p = Path()
        p.move(to: CGPoint(x: center.x, y: center.y - radius))
        p.addLine(to: CGPoint(x: center.x + inner, y: center.y - inner))
        p.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        p.addLine(to: CGPoint(x: center.x + inner, y: center.y + inner))
        p.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        p.addLine(to: CGPoint(x: center.x - inner, y: center.y + inner))
        p.addLine(to: CGPoint(x: center.x - radius, y: center.y))
        p.addLine(to: CGPoint(x: center.x - inner, y: center.y - inner))
        p.closeSubpath()
        return p
    }

    private func pseudoRandom(seed: Int) -> CGFloat {
        var x = UInt64(bitPattern: Int64(seed))
        x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
        x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
        x = x ^ (x >> 31)
        return CGFloat(x % 10_000) / 10_000.0
    }
}

// MARK: - VFX 3: Thanh Liên Kiếm Khí (Nguyệt nha kiếm khí chém tràn viền + Phi kiếm hộ thể)

private struct SwordQiOverflowVFX: View {
    let primary: Color
    let secondary: Color
    let bleedX: CGFloat
    let bleedY: CGFloat
    let animate: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let blend: GraphicsContext.BlendMode = colorScheme == .dark ? .plusLighter : .normal
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !animate)) { timeline in
            let t = animate
                ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                : 0.45

            Canvas { context, size in
                let plate = CGRect(
                    x: bleedX,
                    y: bleedY,
                    width: max(1, size.width - bleedX * 2),
                    height: max(1, size.height - bleedY * 2)
                )

                // Sóng kiếm khí 1: Quét từ trái sang phải, chém xéo tràn qua viền trên
                let p1 = (t * 0.55).truncatingRemainder(dividingBy: 1.0)
                let slash1Alpha = sin(p1 * .pi)
                let slash1Center = CGPoint(
                    x: plate.minX - 10 + CGFloat(p1) * (plate.width + 20),
                    y: plate.minY + 4 - CGFloat(sin(p1 * .pi)) * 8
                )
                let slash1Path = crescentSlashPath(
                    center: slash1Center,
                    width: 84,
                    archHeight: 16,
                    thickness: 7.5,
                    angle: -0.22
                )

                // Sóng kiếm khí 2: Quét ngược nhịp phía dưới
                let p2 = (t * 0.55 + 0.52).truncatingRemainder(dividingBy: 1.0)
                let slash2Alpha = sin(p2 * .pi)
                let slash2Center = CGPoint(
                    x: plate.maxX + 10 - CGFloat(p2) * (plate.width + 20),
                    y: plate.maxY - 4 + CGFloat(sin(p2 * .pi)) * 6
                )
                let slash2Path = crescentSlashPath(
                    center: slash2Center,
                    width: 72,
                    archHeight: -13,
                    thickness: 6.0,
                    angle: 0.18
                )

                // Pass 1: Hào quang kiếm khí mềm (không dùng offscreen blur)
                context.drawLayer { ctx in
                    ctx.blendMode = blend

                    ctx.fill(slash1Path, with: .color(primary.opacity(0.50 * slash1Alpha)))
                    ctx.fill(slash2Path, with: .color(secondary.opacity(0.45 * slash2Alpha)))
                }

                // Pass 2: Lưỡi kiếm khí trắng bén + 3 mũi phi kiếm xoay quỹ đạo quanh danh hiệu
                context.drawLayer { ctx in
                    ctx.blendMode = blend

                    ctx.fill(
                        slash1Path,
                        with: .linearGradient(
                            Gradient(colors: [.clear, secondary.opacity(0.95 * slash1Alpha), Color.white.opacity(0.95 * slash1Alpha), .clear]),
                            startPoint: CGPoint(x: slash1Center.x - 42, y: slash1Center.y),
                            endPoint: CGPoint(x: slash1Center.x + 42, y: slash1Center.y)
                        )
                    )

                    ctx.fill(
                        slash2Path,
                        with: .linearGradient(
                            Gradient(colors: [.clear, Color.white.opacity(0.95 * slash2Alpha), primary.opacity(0.90 * slash2Alpha), .clear]),
                            startPoint: CGPoint(x: slash2Center.x - 36, y: slash2Center.y),
                            endPoint: CGPoint(x: slash2Center.x + 36, y: slash2Center.y)
                        )
                    )

                    // 3 mũi phi kiếm xoay quanh viền danh hiệu
                    let rx = plate.width * 0.52
                    let ry = plate.height * 0.58
                    for i in 0..<3 {
                        let angle = t * 2.1 + Double(i) * (2.0 * .pi / 3.0)
                        let px = plate.midX + CGFloat(cos(angle)) * rx
                        let py = plate.midY + CGFloat(sin(angle)) * ry
                        // Góc tiếp tuyến theo hướng bay của phi kiếm
                        let vx = -CGFloat(sin(angle)) * rx
                        let vy = CGFloat(cos(angle)) * ry
                        let heading = atan2(vy, vx)

                        let blade = spiritSwordNeedlePath(center: CGPoint(x: px, y: py), length: 18, width: 4.2, angle: heading)
                        ctx.fill(blade, with: .color(Color.white.opacity(0.95)))
                        ctx.stroke(blade, with: .color(primary.opacity(0.92)), lineWidth: 1.4)
                    }
                }
            }
        }
    }

    private func crescentSlashPath(
        center: CGPoint,
        width: CGFloat,
        archHeight: CGFloat,
        thickness: CGFloat,
        angle: CGFloat
    ) -> Path {
        let halfW = width / 2
        let outerCtrlY = -archHeight
        let innerCtrlY = -archHeight + (archHeight >= 0 ? thickness : -thickness)

        var p = Path()
        p.move(to: CGPoint(x: -halfW, y: 0))
        p.addQuadCurve(to: CGPoint(x: halfW, y: 0), control: CGPoint(x: 0, y: outerCtrlY))
        p.addQuadCurve(to: CGPoint(x: -halfW, y: 0), control: CGPoint(x: 0, y: innerCtrlY))
        p.closeSubpath()

        var transform = CGAffineTransform(translationX: center.x, y: center.y)
        transform = transform.rotated(by: angle)
        return p.applying(transform)
    }

    private func spiritSwordNeedlePath(center: CGPoint, length: CGFloat, width: CGFloat, angle: CGFloat) -> Path {
        let halfL = length / 2
        let halfW = width / 2
        var p = Path()
        p.move(to: CGPoint(x: halfL, y: 0))               // Mũi kiếm nhọn phía trước
        p.addLine(to: CGPoint(x: -halfL * 0.25, y: -halfW))
        p.addLine(to: CGPoint(x: -halfL, y: 0))           // Đuôi kiếm kéo dài
        p.addLine(to: CGPoint(x: -halfL * 0.25, y: halfW))
        p.closeSubpath()

        var transform = CGAffineTransform(translationX: center.x, y: center.y)
        transform = transform.rotated(by: angle)
        return p.applying(transform)
    }
}
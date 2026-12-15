import SwiftUI
import UIKit
import CryptoKit

/// Cache ảnh đại diện & ảnh khung từ server (RAM `NSCache` + ổ đĩa `Caches`) để cuộn mượt không giật nhấp nháy.
final class RemoteAvatarCache {
    static let shared = RemoteAvatarCache()
    private let cache = NSCache<NSString, UIImage>()
    private let diskDir: URL
    private let ioQueue = DispatchQueue(label: "com.vannhoc.totorox.remoteAvatarCache", qos: .utility)

    private init() {
        cache.countLimit = 150
        cache.totalCostLimit = 32 * 1024 * 1024 // 32 MB
        let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.diskDir = cachesRoot.appendingPathComponent("TotoroxRemoteImageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    func image(for urlString: String) -> UIImage? {
        cache.object(forKey: urlString as NSString)
    }

    func store(_ image: UIImage, for urlString: String, rawData: Data? = nil) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: urlString as NSString, cost: max(1, cost))
        let fileURL = diskFileURL(for: urlString)
        ioQueue.async {
            if let rawData {
                try? rawData.write(to: fileURL, options: .atomic)
            } else if let png = image.pngData() {
                try? png.write(to: fileURL, options: .atomic)
            }
        }
    }

    func loadImage(from url: URL) async -> UIImage? {
        let key = url.absoluteString
        if let mem = image(for: key) {
            return mem
        }

        let fileURL = diskFileURL(for: key)
        if let diskImage = await readFromDisk(fileURL: fileURL) {
            let cost = Int(diskImage.size.width * diskImage.size.height * diskImage.scale * diskImage.scale * 4)
            cache.setObject(diskImage, forKey: key as NSString, cost: max(1, cost))
            return diskImage
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let uiImage = UIImage(data: data) else {
                return nil
            }
            store(uiImage, for: key, rawData: data)
            return uiImage
        } catch {
            return nil
        }
    }

    private func readFromDisk(fileURL: URL) async -> UIImage? {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                guard FileManager.default.fileExists(atPath: fileURL.path),
                      let data = try? Data(contentsOf: fileURL),
                      let img = UIImage(data: data) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: img)
            }
        }
    }

    private func diskFileURL(for urlString: String) -> URL {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return diskDir.appendingPathComponent(hex)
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
            if let cached = RemoteAvatarCache.shared.image(for: url.absoluteString) {
                loadedImage = cached
                return
            }
            if let img = await RemoteAvatarCache.shared.loadImage(from: url) {
                await MainActor.run {
                    loadedImage = img
                }
            }
        }
    }
}

private struct CachedRemoteFrameImage: View {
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
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                fallback()
            }
        }
        .task(id: url.absoluteString) {
            if let cached = RemoteAvatarCache.shared.image(for: url.absoluteString) {
                loadedImage = cached
                return
            }
            if let img = await RemoteAvatarCache.shared.loadImage(from: url) {
                await MainActor.run {
                    loadedImage = img
                }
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
                RemoteAvatarCache.shared.store(processed, for: urlStr, rawData: jpeg)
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

    // Màu Vàng Kim Sa cho Top 1 & thẻ đang trang bị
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

/// Avatar người dùng kèm Khung Danh Hiệu.
/// Tối ưu GPU: giữ nguyên hiệu ứng xoay & nhấp nháy, chỉ animate transform/opacity (không shadow động, không blur, không vẽ lại gradient),
/// tự dừng khi khuất khỏi màn hình, chuyển tab hoặc app vào nền.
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
    @Environment(\.totoroxEffectsVisible) private var effectsVisible
    @Environment(\.scenePhase) private var scenePhase
    @State private var spinDegrees: Double = 0
    @State private var pulseActive: Bool = false
    @State private var isVisible: Bool = false

    private var isAnimationActive: Bool {
        animate && effectsVisible && isVisible && scenePhase == .active && frame?.isAnimated == true && !reduceMotion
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
            // Quầng linh khí phía sau khung: gradient tĩnh, chỉ animate opacity + scaleEffect
            if showAuraHalo, let frame {
                let baseOpacity = colorScheme == .dark ? 0.36 : 0.22
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                primaryColor.opacity(baseOpacity),
                                secondaryColor.opacity(baseOpacity * 0.45),
                                .clear
                            ],
                            center: .center,
                            startRadius: size * 0.32,
                            endRadius: size * 0.72
                        )
                    )
                    .frame(width: size + 16, height: size + 16)
                    .opacity(frame.isAnimated ? (pulseActive ? 1.0 : 0.48) : 0.55)
                    .scaleEffect(frame.isAnimated ? (pulseActive ? 1.05 : 0.96) : 1.0)
            }

            // Avatar tròn bên trong (ưu tiên ẩn danh -> ảnh cục bộ của chính bạn -> ảnh từ server có cache -> chữ cái đầu)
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
            syncAnimations()
        }
        .onDisappear {
            isVisible = false
            stopAnimations()
        }
        .onChange(of: isAnimationActive) { active in
            if active {
                syncAnimations()
            } else {
                stopAnimations()
            }
        }
    }

    private func syncAnimations() {
        guard isAnimationActive else {
            stopAnimations()
            return
        }
        withAnimation(.linear(duration: 4.6).repeatForever(autoreverses: false)) {
            spinDegrees = 360
        }
        withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
            pulseActive = true
        }
    }

    private func stopAnimations() {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            spinDegrees = 0
            pulseActive = false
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
            }
    }

    @ViewBuilder
    private func frameOverlay(for frame: TitleFrameInfo) -> some View {
        ZStack {
            if frame.hasImage,
               let url = APIService.shared.titleFrameImageURL(relativePath: frame.imageUrl) {
                CachedRemoteFrameImage(url: url, size: size + 10) {
                    presetRing(for: frame)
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
            // Viền phụ mỏng tạo chiều sâu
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
                // Gradient tĩnh, chỉ xoay layer bằng rotationEffect
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            colors: [.red, .orange, .yellow, XianxiaPalette.auroraGlow, .cyan, .blue, .purple, .red],
                            center: .center,
                            angle: .degrees(0)
                        ),
                        lineWidth: 3.1
                    )
                    .frame(width: ringSize, height: ringSize)
                    .rotationEffect(.degrees(spinDegrees))
            } else if style == "neon_pulse" {
                // Gradient tĩnh, chỉ animate opacity + scaleEffect
                Circle()
                    .strokeBorder(
                        LinearGradient(colors: [primaryColor, secondaryColor, primaryColor], startPoint: .top, endPoint: .bottom),
                        lineWidth: 2.8
                    )
                    .frame(width: ringSize, height: ringSize)
                    .opacity(pulseActive ? 1.0 : 0.68)
                    .scaleEffect(pulseActive ? 1.03 : 0.98)
            } else if let fx = TitleFX(rawValue: style) {
                TitleFXRing(fx: fx, primary: primaryColor, secondary: secondaryColor,
                            size: ringSize, active: isAnimationActive)
                    .id(isAnimationActive)
            } else {
                // aurora_green / golden_shimmer / flame_orbit / cyber_frost / thunder_strike / sword_qi
                // Gradient tĩnh, xoay bằng rotationEffect trên GPU (không redraw gradient, không shadow)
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
                            angle: .degrees(0)
                        ),
                        lineWidth: 3.0
                    )
                    .frame(width: ringSize, height: ringSize)
                    .rotationEffect(.degrees(spinDegrees))

                // Hạt linh khí xoay quanh vòng khung
                if isAnimationActive {
                    Circle()
                        .fill(Color.white)
                        .frame(width: max(3.5, size * 0.085), height: max(3.5, size * 0.085))
                        .overlay(
                            Circle().strokeBorder(secondaryColor.opacity(0.85), lineWidth: 0.8)
                        )
                        .offset(y: -(ringSize / 2))
                        .rotationEffect(.degrees(spinDegrees))
                }
            }
        }
    }
}

/// Khung danh hiệu cỡ nhỏ dùng chung duy nhất cho mọi nơi (Tab Danh hiệu, Chat/Diễn đàn, BXH Nạp, Avatar Sheet).
/// Dải sáng chéo rộng quét chậm trên mặt danh hiệu (giữ như bản cũ), không blur, không shadow động,
/// tự dừng khi khuất khỏi màn hình, chuyển tab hoặc app vào nền.
struct TitleBadgePillView: View {
    let frame: TitleFrameInfo
    var compact: Bool = true
    var animate: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.totoroxEffectsVisible) private var effectsVisible
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible: Bool = false
    @State private var shimmerPhase: CGFloat = -0.6

    private var isAnimationActive: Bool {
        animate && effectsVisible && isVisible && scenePhase == .active && frame.isAnimated && !reduceMotion
    }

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
                .font(.system(size: compact ? 10 : 12, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(textColor)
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

                // Lớp bóng kính mảnh tĩnh
                LinearGradient(
                    colors: [Color.white.opacity(0.22), .clear],
                    startPoint: .top,
                    endPoint: .center
                )

                // Dải sáng chéo rộng quét chậm cho danh hiệu động (như bản cũ)
                if isAnimationActive, let fx = TitleFX(rawValue: frame.effectStyle.lowercased()) {
                    TitleFXPill(fx: fx, compact: compact)
                } else if isAnimationActive {
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.48), .clear],
                        startPoint: UnitPoint(x: shimmerPhase, y: 0),
                        endPoint: UnitPoint(x: shimmerPhase + 0.42, y: 1)
                    )
                    .allowsHitTesting(false)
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
        .onAppear {
            isVisible = true
            syncShimmer()
        }
        .onDisappear {
            isVisible = false
            stopShimmer()
        }
        .onChange(of: isAnimationActive) { active in
            if active {
                syncShimmer()
            } else {
                stopShimmer()
            }
        }
    }

    private func syncShimmer() {
        guard isAnimationActive else {
            stopShimmer()
            return
        }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            shimmerPhase = -0.6
        }
        withAnimation(.linear(duration: 2.6).repeatForever(autoreverses: false)) {
            shimmerPhase = 1.35
        }
    }

    private func stopShimmer() {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            shimmerPhase = -0.6
        }
    }
}

// MARK: - 10 hiệu ứng mới (chỉ animate rotation / offset / opacity / scale)

enum TitleFX: String {
    case comet, twinOrbit = "twin_orbit", runeCircle = "rune_circle", doubleRing = "double_ring"
    case ripple, heartbeat, starlight, lightningFlash = "lightning_flash"
    case petalOrbit = "petal_orbit", yinYang = "yin_yang"
}

private func fxLoop(_ active: Bool, _ duration: Double, reverses: Bool = false) -> Animation? {
    guard active else { return nil }
    let base: Animation = reverses ? .easeInOut(duration: duration) : .linear(duration: duration)
    return base.repeatForever(autoreverses: reverses)
}

struct TitleFXRing: View {
    let fx: TitleFX
    let primary: Color
    let secondary: Color
    let size: CGFloat
    let active: Bool
    @State private var on = false

    var body: some View {
        content
            .frame(width: size, height: size)
            .onAppear { if active { on = true } }
    }

    private func ring(_ color: Color, _ width: CGFloat = 2.6) -> some View {
        Circle().strokeBorder(color, lineWidth: width)
    }

    private func arc(_ from: CGFloat, _ to: CGFloat, _ color: Color) -> some View {
        Circle().trim(from: from, to: to)
            .stroke(color, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
    }

    private func spin<V: View>(_ view: V, _ duration: Double, clockwise: Bool = true) -> some View {
        view
            .rotationEffect(.degrees(on ? (clockwise ? 360 : -360) : 0))
            .animation(fxLoop(active, duration), value: on)
    }

    @ViewBuilder private var content: some View {
        switch fx {
        case .comet:
            ZStack {
                ring(primary.opacity(0.35))
                spin(Circle().trim(from: 0, to: 0.4)
                    .stroke(AngularGradient(colors: [.clear, secondary, .white], center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(144)),
                            style: StrokeStyle(lineWidth: 3.2, lineCap: .round)), 2.0)
            }
        case .twinOrbit:
            ZStack {
                ring(primary)
                spin(ZStack {
                    dot(.white).offset(y: -size / 2)
                    dot(secondary).offset(y: size / 2)
                }, 3.0)
            }
        case .runeCircle:
            ZStack {
                ring(primary.opacity(0.45), 1.4)
                spin(Circle().stroke(secondary, style: StrokeStyle(lineWidth: 3, dash: [3, 5])), 9.0)
            }
        case .doubleRing:
            ZStack {
                spin(arc(0, 0.65, primary), 3.5)
                spin(arc(0.2, 0.7, secondary).padding(-3.5), 2.5, clockwise: false)
            }
        case .ripple:
            ZStack {
                ring(primary)
                ring(secondary, 1.6)
                    .scaleEffect(on ? 1.22 : 1)
                    .opacity(on ? 0 : 0.9)
                    .animation(fxLoop(active, 1.6), value: on)
            }
        case .heartbeat:
            ring(primary, 3)
                .scaleEffect(on ? 1.08 : 0.98)
                .animation(fxLoop(active, 0.55, reverses: true), value: on)
        case .starlight:
            ZStack {
                ring(primary)
                ForEach(0..<4, id: \.self) { i in
                    Image(systemName: "sparkle")
                        .font(.system(size: max(6, size * 0.17), weight: .bold))
                        .foregroundStyle(i % 2 == 0 ? Color.white : secondary)
                        .opacity((i % 2 == 0) == on ? 1 : 0.2)
                        .offset(y: -size / 2)
                        .rotationEffect(.degrees(Double(i) * 90 + 45))
                }
                .animation(fxLoop(active, 0.9, reverses: true), value: on)
            }
        case .lightningFlash:
            ZStack {
                ring(primary)
                ZStack {
                    arc(0.05, 0.18, .white)
                    arc(0.52, 0.68, secondary)
                }
                .opacity(on ? 1 : 0.1)
                .animation(fxLoop(active, 0.35, reverses: true), value: on)
            }
        case .petalOrbit:
            ZStack {
                ring(primary.opacity(0.7), 1.8)
                spin(ZStack {
                    ForEach(0..<5, id: \.self) { i in
                        Image(systemName: "leaf.fill")
                            .font(.system(size: max(6, size * 0.14)))
                            .foregroundStyle(secondary)
                            .offset(y: -size / 2)
                            .rotationEffect(.degrees(Double(i) * 72))
                    }
                }, 7.0)
            }
        case .yinYang:
            spin(ZStack {
                arc(0.02, 0.48, primary)
                arc(0.52, 0.98, secondary)
                dot(secondary).offset(y: -size / 2)
                dot(primary).offset(y: size / 2)
            }, 4.0)
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: max(4, size * 0.1), height: max(4, size * 0.1))
    }
}

/// Hiệu ứng trên khung tên nhỏ. Chỉ được tạo khi đang hiển thị và được phép chuyển động.
struct TitleFXPill: View {
    let fx: TitleFX
    let compact: Bool
    @State private var on = false

    var body: some View {
        content
            .allowsHitTesting(false)
            .onAppear { on = true }
    }

    private func band(_ width: CGFloat, _ color: Color) -> some View {
        LinearGradient(colors: [.clear, color, .clear], startPoint: .leading, endPoint: .trailing)
            .frame(width: width)
    }

    private func sweep(_ width: CGFloat, _ duration: Double, reverses: Bool = false) -> some View {
        band(width, .white.opacity(0.5))
            .offset(x: on ? 100 : -100)
            .animation(fxLoop(true, duration, reverses: reverses), value: on)
    }

    private func breathe(_ duration: Double, _ peak: Double) -> some View {
        Color.white
            .opacity(on ? peak : 0)
            .animation(fxLoop(true, duration, reverses: true), value: on)
    }

    @ViewBuilder private var content: some View {
        switch fx {
        case .comet: sweep(60, 1.5)
        case .twinOrbit: sweep(24, 1.4, reverses: true)
        case .runeCircle:
            HStack(spacing: 14) { band(10, .white.opacity(0.4)); band(10, .white.opacity(0.4)) }
                .offset(x: on ? 100 : -100)
                .animation(fxLoop(true, 3.5), value: on)
        case .doubleRing:
            ZStack {
                sweep(22, 2.4)
                sweep(22, 2.4).scaleEffect(x: -1)
            }
        case .ripple:
            Capsule().stroke(Color.white, lineWidth: 1.5)
                .scaleEffect(on ? 1.1 : 0.2)
                .opacity(on ? 0 : 0.8)
                .animation(fxLoop(true, 1.6), value: on)
        case .heartbeat: breathe(0.55, 0.28)
        case .lightningFlash: breathe(0.18, 0.35)
        case .starlight, .petalOrbit:
            HStack {
                Image(systemName: fx == .starlight ? "sparkle" : "leaf.fill").opacity(on ? 0.9 : 0.1)
                Spacer()
                Image(systemName: fx == .starlight ? "sparkle" : "leaf.fill").opacity(on ? 0.1 : 0.9)
            }
            .font(.system(size: compact ? 6 : 8))
            .foregroundStyle(.white)
            .padding(.horizontal, 1)
            .animation(fxLoop(true, 0.9, reverses: true), value: on)
        case .yinYang: sweep(70, 2.2, reverses: true)
        }
    }
}

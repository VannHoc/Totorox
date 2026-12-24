import SwiftUI
import UIKit
import CryptoKit

private actor RemoteImageCoalescer {
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    func run(for key: String, operation: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
        if let existing = inFlight[key] {
            return await existing.value
        }
        let task = Task<UIImage?, Never> {
            await operation()
        }
        inFlight[key] = task
        let result = await task.value
        inFlight.removeValue(forKey: key)
        return result
    }
}

/// Cache ảnh đại diện & ảnh khung từ server (RAM `NSCache` + ổ đĩa `Caches`) để cuộn mượt 120Hz.
/// Gộp request trùng URL (coalescing) và decode ảnh nền (`preparingForDisplay`) để không khựng main thread.
final class RemoteAvatarCache: @unchecked Sendable {
    static let shared = RemoteAvatarCache()
    private let cache = NSCache<NSString, UIImage>()
    private let diskDir: URL
    private let ioQueue = DispatchQueue(label: "com.vannhoc.totorox.remoteAvatarCache", qos: .utility)
    private let coalescer = RemoteImageCoalescer()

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

    func clear() {
        cache.removeAllObjects()
        let dir = diskDir
        ioQueue.async {
            let fm = FileManager.default
            if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for f in files {
                    try? fm.removeItem(at: f)
                }
            }
        }
    }

    func store(_ image: UIImage, for urlString: String, rawData: Data? = nil) {
        let prepared = Self.prepareOffMainThread(image)
        cache.setObject(prepared, forKey: urlString as NSString, cost: Self.imageCost(prepared))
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

        return await coalescer.run(for: key) { [weak self] in
            guard let self else { return nil }
            if let mem = self.image(for: key) {
                return mem
            }

            let fileURL = self.diskFileURL(for: key)
            if let diskImage = await self.readFromDisk(fileURL: fileURL) {
                self.cache.setObject(diskImage, forKey: key as NSString, cost: Self.imageCost(diskImage))
                return diskImage
            }

            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      let uiImage = UIImage(data: data) else {
                    return nil
                }
                let prepared = Self.prepareOffMainThread(uiImage)
                self.cache.setObject(prepared, forKey: key as NSString, cost: Self.imageCost(prepared))
                self.ioQueue.async {
                    try? data.write(to: fileURL, options: .atomic)
                }
                return prepared
            } catch {
                return nil
            }
        }
    }

    private static func imageCost(_ image: UIImage) -> Int {
        let pixels = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        return max(1, pixels)
    }

    private static func prepareOffMainThread(_ image: UIImage) -> UIImage {
        image.preparingForDisplay() ?? image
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
                let prepared = img.preparingForDisplay() ?? img
                continuation.resume(returning: prepared)
            }
        }
    }

    private func diskFileURL(for urlString: String) -> URL {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        var hex = ""
        hex.reserveCapacity(64)
        for byte in digest {
            hex.append(Self.hexDigits[Int(byte >> 4)])
            hex.append(Self.hexDigits[Int(byte & 0x0F)])
        }
        return diskDir.appendingPathComponent(hex)
    }

    private static let hexDigits: [Character] = Array("0123456789abcdef")
}

private struct CachedRemoteAvatarImage<Fallback: View>: View {
    let url: URL
    let size: CGFloat
    let fallback: () -> Fallback

    @State private var loadedImage: UIImage? = nil

    init(url: URL, size: CGFloat, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.url = url
        self.size = size
        self.fallback = fallback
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
                if loadedImage !== cached {
                    loadedImage = cached
                }
                return
            }
            if let img = await RemoteAvatarCache.shared.loadImage(from: url) {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    loadedImage = img
                }
            }
        }
    }
}

private struct CachedRemoteFrameImage<Fallback: View>: View {
    let url: URL
    let size: CGFloat
    let fallback: () -> Fallback

    @State private var loadedImage: UIImage? = nil

    init(url: URL, size: CGFloat, @ViewBuilder fallback: @escaping () -> Fallback) {
        self.url = url
        self.size = size
        self.fallback = fallback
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
            let key = url.absoluteString
            if let cached = RemoteAvatarCache.shared.image(for: key) {
                if loadedImage !== cached {
                    loadedImage = cached
                }
                return
            }
            if let img = await RemoteAvatarCache.shared.loadImage(from: url) {
                guard !Task.isCancelled else { return }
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
    /// Parse hex trực tiếp trên UTF-8 (không cấp phát chuỗi tạm khi render danh sách 120Hz).
    init(hexString: String, fallback: Color = .accentColor) {
        var value: UInt64 = 0
        var digits = 0
        for byte in hexString.utf8 {
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x23 {
                continue
            }
            let nibble: UInt64
            if byte >= 0x30 && byte <= 0x39 {
                nibble = UInt64(byte - 0x30)
            } else if byte >= 0x41 && byte <= 0x46 {
                nibble = UInt64(byte - 0x41 + 10)
            } else if byte >= 0x61 && byte <= 0x66 {
                nibble = UInt64(byte - 0x61 + 10)
            } else {
                self = fallback
                return
            }
            value = (value << 4) | nibble
            digits += 1
            if digits > 6 {
                self = fallback
                return
            }
        }
        guard digits == 6 else {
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

// MARK: - Isolated GPU-Only Animation Modifiers (Zero Parent Body Re-evaluation)

private struct GPUPulseAuraModifier: ViewModifier {
    let isAnimatedFrame: Bool
    let active: Bool
    let duration: Double
    let lowOpacity: Double
    let highOpacity: Double
    let idleOpacity: Double
    let lowScale: CGFloat
    let highScale: CGFloat

    @State private var pulsing = false

    func body(content: Content) -> some View {
        let op: Double = isAnimatedFrame ? (active ? (pulsing ? highOpacity : lowOpacity) : lowOpacity) : idleOpacity
        let sc: CGFloat = isAnimatedFrame ? (active ? (pulsing ? highScale : lowScale) : lowScale) : 1.0
        content
            .opacity(op)
            .scaleEffect(sc)
            .onAppear { sync(active && isAnimatedFrame) }
            .onDisappear { stop() }
            .onChange(of: active && isAnimatedFrame) { sync($0) }
    }

    private func sync(_ shouldRun: Bool) {
        guard shouldRun else {
            stop()
            return
        }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) { pulsing = false }
        withAnimation(.easeInOut(duration: duration).repeatForever(autoreverses: true)) {
            pulsing = true
        }
    }

    private func stop() {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) { pulsing = false }
    }
}

// MARK: - Đường nét riêng cho khung và danh hiệu

private enum Regalia: String, Hashable {
    case sword, crown, ember, aurora, storm, frost, origin, elite, warrior

    case glass, meridian, meteor, eclipse, talisman, heavens, water, heart
    case galaxy, thunder, peach, taiji, seal, silkCloud, lotus

    init(_ frame: TitleFrameInfo) {
        let style = frame.effectStyle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch style {
        case "sword_qi": self = .sword
        case "golden_shimmer": self = .crown
        case "flame_orbit": self = .ember
        case "aurora_green": self = .aurora
        case "thunder_strike": self = .storm
        case "cyber_frost": self = .frost
        case "rainbow_spin": self = .glass
        case "neon_pulse": self = .meridian
        case "comet": self = .meteor
        case "twin_orbit": self = .eclipse
        case "rune_circle": self = .talisman
        case "double_ring": self = .heavens
        case "ripple": self = .water
        case "heartbeat": self = .heart
        case "starlight": self = .galaxy
        case "lightning_flash": self = .thunder
        case "petal_orbit": self = .peach
        case "yin_yang": self = .taiji
        case "origin": self = .origin
        case "elite": self = .elite
        case "warrior": self = .warrior
        case "lotus": self = .lotus
        default:
            switch (frame.slug, style) {
            case ("topup_20k", "solid"): self = .origin
            case ("topup_30k", "gradient"): self = .elite
            case ("usage_50", "gradient"): self = .warrior
            default:
                // A renamed title keeps its server text. Only use the name if no preset matched.
                let locale = Locale(identifier: "vi_VN")
                let name = frame.name.lowercased(with: locale)
                    .folding(options: .diacriticInsensitive, locale: locale)
                    .replacingOccurrences(of: "đ", with: "d")
                    .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                switch name {
                case "kiem ton": self = .sword
                case "chi ton": self = .crown
                case "phan thien hoa diem", "lua": self = .ember
                case "cuc quang": self = .aurora
                case "cuu thien loi kiep": self = .storm
                case "bang tinh": self = .frost
                case "khoi nguyen": self = .origin
                case "tinh anh": self = .elite
                case "chien binh": self = .warrior
                default:
                    switch style {
                    case "solid": self = .seal
                    case "gradient": self = .silkCloud
                    default: self = .lotus
                    }
                }
            }
        }
    }

    var isAdditional: Bool {
        switch self {
        case .sword, .crown, .ember, .aurora, .storm, .frost, .origin, .elite, .warrior: return false
        default: return true
        }
    }

    var usesServerPalette: Bool { self == .seal || self == .silkCloud || self == .lotus }

    // Tên danh hiệu do Admin đặt; chỉ dùng tên hiệu ứng khi tên danh hiệu để trống.
    var displayName: String {
        switch self {
        case .sword: return "Kiếm Tôn"
        case .crown: return "Chí Tôn"
        case .ember: return "Phần Thiên Hỏa Diễm"
        case .aurora: return "Cực Quang"
        case .storm: return "Cửu Thiên Lôi Kiếp"
        case .frost: return "Băng Tinh"
        case .origin: return "Khởi Nguyên"
        case .elite: return "Tinh Anh"
        case .warrior: return "Chiến Binh"
        case .glass: return "Lưu Ly"
        case .meridian: return "Linh Mạch"
        case .meteor: return "Lưu Tinh"
        case .eclipse: return "Nhật Nguyệt"
        case .talisman: return "Thiên Phù"
        case .heavens: return "Càn Khôn"
        case .water: return "Bích Thủy"
        case .heart: return "Huyết Tâm"
        case .galaxy: return "Tinh Hà"
        case .thunder: return "Lôi Đình"
        case .peach: return "Đào Hoa"
        case .taiji: return "Thái Cực"
        case .seal: return "Ngọc Ấn"
        case .silkCloud: return "Vân Cẩm"
        case .lotus: return "Thanh Liên"
        }
    }

    func title(for frame: TitleFrameInfo) -> String {
        let label = frame.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? displayName : label
    }

    var artwork: FrameArt {
        switch self {
        case .sword: return FrameArt.sword
        case .crown: return FrameArt.crown
        case .ember: return FrameArt.ember
        case .aurora: return FrameArt.aurora
        case .storm: return FrameArt.storm
        case .frost: return FrameArt.frost
        case .origin: return FrameArt.origin
        case .elite: return FrameArt.elite
        case .warrior: return FrameArt.warrior
        case .glass: return FrameArt.glass
        case .meridian: return FrameArt.meridian
        case .meteor: return FrameArt.meteor
        case .eclipse: return FrameArt.eclipse
        case .talisman: return FrameArt.talisman
        case .heavens: return FrameArt.heavens
        case .water: return FrameArt.water
        case .heart: return FrameArt.heart
        case .galaxy: return FrameArt.galaxy
        case .thunder: return FrameArt.thunder
        case .peach: return FrameArt.peach
        case .taiji: return FrameArt.taiji
        case .seal: return FrameArt.seal
        case .silkCloud: return FrameArt.silkCloud
        case .lotus: return FrameArt.lotus
        }
    }
}

extension TitleFrameInfo {
    var regaliaTitle: String { Regalia(self).title(for: self) }
}

// Paths use a 100-unit avatar diameter or a 200 × 48 title area.
// Static storage keeps path construction and hex decoding out of the scroll loop.
private extension Path {
    mutating func disc(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) {
        addEllipse(in: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry))
    }

    mutating func twinkle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
        let w = radius * 0.76
        let dx = radius * 0.1
        let dy = radius * 0.12
        start(x, y - radius)
        quad(x + dx, y - dy, x + w, y)
        quad(x + dx, y + dy, x, y + radius)
        quad(x - dx, y + dy, x - w, y)
        quad(x - dx, y - dy, x, y - radius)
        closeSubpath()
    }

    mutating func start(_ x: CGFloat, _ y: CGFloat) { move(to: CGPoint(x: x, y: y)) }
    mutating func line(_ x: CGFloat, _ y: CGFloat) { addLine(to: CGPoint(x: x, y: y)) }
    mutating func quad(_ a: CGFloat, _ b: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: a, y: b))
    }
    mutating func cubic(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
    }
}

private struct FrameArt {
    enum Paint: Equatable {
        case ink, silk, steel, heat, fire, rim, light, ruby, base, white, ice, enamel
        case diadem, gleam, sunGold, honey, quill, rubyGold, throne

        case aura, veil, opal, shell, jet, ivory, noir, moonbeam, sunbeam, blush, leaf
        case nimbus, solar, lunar

        var isBloom: Bool { self == .nimbus || self == .solar || self == .lunar }

        var start: CGPoint {
            switch self {
            case .aura, .fire, .heat: return CGPoint(x: 0.5, y: 1)
            case .opal, .veil: return CGPoint(x: 0, y: 0.4)
            case .ink: return CGPoint(x: 0, y: 0.35)
            case .throne: return CGPoint(x: 0, y: 0.5)
            case .sunGold, .honey, .quill, .rubyGold, .gleam, .diadem: return CGPoint(x: 0.5, y: 0)
            default: return .zero
            }
        }

        var end: CGPoint {
            switch self {
            case .aura, .fire, .heat: return CGPoint(x: 0.5, y: 0)
            case .opal, .veil: return CGPoint(x: 1, y: 0.6)
            case .ink: return CGPoint(x: 1, y: 0.65)
            case .throne: return CGPoint(x: 1, y: 0.5)
            case .sunGold, .honey, .quill, .rubyGold, .gleam, .diadem: return CGPoint(x: 0.5, y: 1)
            case .steel: return CGPoint(x: 0.82, y: 0.28)
            default: return CGPoint(x: 0.82, y: 0.7)
            }
        }
    }
    enum Motion: Equatable {
        case still, comet, facet, glint, ruby, edge, flick, frost, mist, cinder, coal, westFork, eastFork, rimPowder, rimDrift, rimDust, badgePowder, badgeDrift, badgeDust, gem, ash, flare
        case blade, gold, bolt, flow, westLeader, eastLeader, rise, flicker, wave, ripple, flight, mantle, down

        case refraction, noon, cometTail, backward, mantra, flickerA, flickerB
        case lightOne, lightTwo, sail, pendulum, sun, moon, breatheJade
        case sparkBeat, lifeblood, shimmer, currents, streak, trailOfStars, rift
        case glyph, floating, drop, pool, afterwave, petalA, petalB

        var isTransient: Bool {
            switch self {
            case .shimmer, .currents, .streak, .trailOfStars, .rift, .drop, .pool, .afterwave, .petalA, .petalB: return true
            case .westLeader, .eastLeader, .westFork, .eastFork, .rimPowder, .rimDrift, .rimDust, .badgePowder, .badgeDrift, .badgeDust: return true
            case .blade, .bolt, .gold, .flow, .coal, .cinder, .comet, .facet, .ash, .flare: return true
            default: return false
            }
        }
    }
    struct Layer {
        let paint: Paint
        let motion: Motion
        let width: CGFloat
        let alpha: Double
        let pivot: CGPoint?
        let path: Path

        init(_ paint: Paint, _ motion: Motion = .still, width: CGFloat = 0, alpha: Double = 1, mirrorAt: CGFloat? = nil,
             pivot: CGPoint? = nil,
             draw: (inout Path) -> Void) {
            self.paint = paint
            self.motion = motion
            self.width = width
            self.alpha = alpha
            self.pivot = pivot
            var p = Path()
            draw(&p)
            if let axis = mirrorAt {
                let mirrored = p.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 2 * axis, ty: 0))
                p.addPath(mirrored)
            }
            self.path = p
        }
    }
    private(set) var base: Color
    let light: Color
    private(set) var enamel, rim: Color
    let ring, tag: [Layer]
    private(set) var trailing: Color

    init(_ base: String, _ enamel: String, _ rim: String, _ light: String, end: String? = nil,
         ring: [Layer], tag: [Layer]) {
        func color(_ value: String) -> Color { Color(hexString: "#" + value, fallback: .white) }
        self.base = color(base)
        self.enamel = color(enamel)
        self.rim = color(rim)
        self.light = color(light)
        self.trailing = color(end ?? enamel)
        self.ring = ring
        self.tag = tag
    }

    // Preserve the initial server palettes when only the outline is inferred from a starter slug.
    func tinted(for frame: TitleFrameInfo, kind: Regalia) -> Self {
        if kind.usesServerPalette {
            var copy = self
            let primary = Color(hexString: frame.primaryColor, fallback: rim)
            let secondary = Color(hexString: frame.secondaryColor, fallback: enamel)
            copy.rim = primary
            copy.enamel = kind == .seal ? primary : secondary
            copy.trailing = primary
            // Text only sits on the center panel. Keep custom colors on the outer sections.
            if let rgb = UInt32(frame.textColor.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) {
                func component(_ value: UInt32) -> Double {
                    let v = Double(value & 255) / 255
                    return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
                }
                let luminance = 0.2126 * component(rgb >> 16) + 0.7152 * component(rgb >> 8) + 0.0722 * component(rgb)
                if luminance < 0.18 { copy.base = .white }
                else if luminance < 0.32 { copy.base = .black }
            }
            return copy
        }
        guard !frame.isAnimated, ["solid", "gradient"].contains(frame.effectStyle.lowercased()),
              ["topup_20k", "topup_30k", "usage_50"].contains(frame.slug) else { return self }
        var copy = self
        copy.rim = XianxiaPalette.primaryColor(for: frame)
        copy.enamel = XianxiaPalette.secondaryColor(for: frame)
        copy.trailing = copy.enamel
        return copy
    }

    private static let diademTones: [Color] = [
        Color(hexString: "#FFF4AA", fallback: .orange).opacity(0.88),
        Color(hexString: "#FFD44B", fallback: .orange).opacity(0.94),
        Color(hexString: "#FF8B1B", fallback: .orange).opacity(0.84),
        Color(hexString: "#FFD968", fallback: .orange).opacity(0.86),
        Color(hexString: "#F25C0C", fallback: .orange).opacity(0.78)
    ]

    private static let gleamTones: [Color] = [
        Color(hexString: "#FFF0A8", fallback: .orange).opacity(0.8),
        Color(hexString: "#FFFFEA", fallback: .orange).opacity(1),
        Color(hexString: "#FFD33B", fallback: .orange).opacity(0.7)
    ]

    private static let sunGoldTones: [Color] = [
        Color(hexString: "#FFFFBE", fallback: .orange).opacity(0.46),
        Color(hexString: "#FFDA55", fallback: .orange).opacity(0.95),
        Color(hexString: "#FFA324", fallback: .orange).opacity(0.89),
        Color(hexString: "#FE6821", fallback: .orange).opacity(0.78),
        Color(hexString: "#E74610", fallback: .orange).opacity(0.33),
        Color(hexString: "#FF8625", fallback: .orange).opacity(0.78),
        Color(hexString: "#FFD36A", fallback: .orange).opacity(0.24)
    ]

    private static let honeyTones: [Color] = [
        Color(hexString: "#FF991A", fallback: .orange).opacity(0.08),
        Color(hexString: "#FF6820", fallback: .orange).opacity(0.45),
        Color(hexString: "#E23E0F", fallback: .orange).opacity(0.74),
        Color(hexString: "#BF2B0A", fallback: .orange).opacity(0.57),
        Color(hexString: "#9F240D", fallback: .orange).opacity(0.35),
        Color(hexString: "#E14709", fallback: .orange).opacity(0.04)
    ]

    private static let quillTones: [Color] = [
        Color(hexString: "#FFF49F", fallback: .orange).opacity(0.34),
        Color(hexString: "#FFF073", fallback: .orange).opacity(0.89),
        Color(hexString: "#FFCC37", fallback: .orange).opacity(0.96),
        Color(hexString: "#FF9F17", fallback: .orange).opacity(0.52),
        Color(hexString: "#FF6728", fallback: .orange).opacity(0.44),
        Color(hexString: "#FFB32C", fallback: .orange).opacity(0.72),
        Color(hexString: "#FFE599", fallback: .orange).opacity(0.29)
    ]

    private static let rubyGoldTones: [Color] = [
        Color(hexString: "#FFF9B5", fallback: .orange).opacity(0.44),
        Color(hexString: "#FFD64B", fallback: .orange).opacity(0.91),
        Color(hexString: "#F7730E", fallback: .orange).opacity(0.83),
        Color(hexString: "#FFD85A", fallback: .orange).opacity(0.96),
        Color(hexString: "#FFF29F", fallback: .orange).opacity(0.64)
    ]

    private static let throneTones: [Color] = [
        Color(hexString: "#ED5614", fallback: .orange).opacity(0),
        Color(hexString: "#AF3913", fallback: .orange).opacity(0.68),
        Color(hexString: "#671B0F", fallback: .orange).opacity(0.94),
        Color(hexString: "#4B100E", fallback: .orange).opacity(0.98),
        Color(hexString: "#6C190D", fallback: .orange).opacity(0.94),
        Color(hexString: "#A53713", fallback: .orange).opacity(0.68),
        Color(hexString: "#EC641F", fallback: .orange).opacity(0)
    ]

    private static let opalPalette: [Color] = ["#FF86BB", "#F9B0FF", "#AC9FFF", "#67CFFF", "#64FFE3", "#FFE782", "#FF9377"].map { Color(hexString: $0) }
    private static let shellPalette: [Color] = ["#FC9BBA", "#E7B0FF", "#9DDEFF", "#FFFDC2"].map { Color(hexString: $0) }
    private static let jetPalette: [Color] = ["#405462", "#091C23", "#101518"].map { Color(hexString: $0) }
    private static let ivoryPalette: [Color] = ["#FFF9E1", "#EDF6EE", "#AEC8CC"].map { Color(hexString: $0) }
    private static let noirPalette: [Color] = ["#071727"].map { Color(hexString: $0) }
    private static let moonbeamPalette: [Color] = ["#B9E9FF"].map { Color(hexString: $0) }
    private static let sunbeamPalette: [Color] = ["#FFB534"].map { Color(hexString: $0) }
    private static let blushPalette: [Color] = ["#FF7F9C"].map { Color(hexString: $0) }
    private static let leafPalette: [Color] = ["#85C6AC"].map { Color(hexString: $0) }

    func colors(_ paint: Paint) -> [Color] {
        switch paint {
        case .ink: return [enamel, base, base, base, trailing]
        case .aura: return [enamel, rim, light]
        case .veil: return [rim.opacity(0), rim.opacity(0.6), light.opacity(0.87), rim.opacity(0.53), rim.opacity(0)]
        case .nimbus, .solar, .lunar:
            let hue = paint == .nimbus ? rim : Color(hexString: paint == .solar ? "#FFB64D" : "#87D9FF")
            return [hue, hue.opacity(0.67), hue.opacity(0.3), hue.opacity(0.07), hue.opacity(0)]
        case .opal: return Self.opalPalette
        case .shell: return Self.shellPalette
        case .jet: return Self.jetPalette
        case .ivory: return Self.ivoryPalette
        case .noir: return Self.noirPalette
        case .moonbeam: return Self.moonbeamPalette
        case .sunbeam: return Self.sunbeamPalette
        case .blush: return Self.blushPalette
        case .leaf: return Self.leafPalette
        case .silk: return [enamel, rim, light, rim, enamel, light]
        case .steel: return [rim, light, enamel, rim, light, rim]
        case .fire: return [enamel, light, rim, enamel, rim]
        case .heat: return [rim, light, .white, rim]
        case .light: return [light]
        case .enamel: return [enamel]
        case .diadem: return Self.diademTones
        case .gleam: return Self.gleamTones
        case .sunGold: return Self.sunGoldTones
        case .honey: return Self.honeyTones
        case .quill: return Self.quillTones
        case .rubyGold: return Self.rubyGoldTones
        case .throne: return Self.throneTones
        case .white: return [.white]
        case .ice: return [Color(red: 0.12, green: 0.62, blue: 0.94)]
        case .rim: return [rim]
        case .base: return [base]
        case .ruby: return [Color(red: 0.86, green: 0.09, blue: 0.16)]
        }
    }
}

// Limit the label to the dark center panel. Wings shrink together with the available width.
private struct CrownTitleLayout: Layout {
    let compact: Bool
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let label = subviews.first?.sizeThatFits(.unspecified).width ?? 0
        let preferred = max((compact ? 111 : 161) * scale, (label + 5) / 0.46)
        return CGSize(width: min(proposal.width ?? preferred, preferred),
                      height: (compact ? 29 : 39) * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let center = CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.575)
        let space = ProposedViewSize(width: bounds.width * 0.46, height: bounds.height * 0.56)
        subviews.first?.place(at: center, anchor: .center, proposal: space)
    }
}

// Coordinates are sampled once per design. Copies in the feed only scale the cached paths.
private enum CrownWingCycle {
    static let steps = 32
    static let times = (0...steps).map { Double($0) / Double(steps) }
    private static let portrait = poses(FrameArt.crown.ring, isTag: false)
    private static let title = poses(FrameArt.crown.tag, isTag: true)

    static func frames(isTag: Bool, index: Int, transform: CGAffineTransform) -> [CGPath] {
        let source = isTag ? title[index] : portrait[index]
        var matrix = transform
        return source.map { $0.copy(using: &matrix) ?? $0 }
    }

    private static func poses(_ layers: [FrameArt.Layer], isTag: Bool) -> [[CGPath]] {
        layers.map { part -> [CGPath] in
            let row: CGFloat
            switch part.motion {
            case .flight: row = 0
            case .mantle: row = 1
            case .down: row = 2
            default: return []
            }
            let original = part.path.cgPath
            let sequence: [CGPath] = (0..<steps).map { i in
                let phase = CGFloat(i) * 2 * CGFloat.pi / CGFloat(steps)
                return bend(original, isTag: isTag, row: row, phase: phase)
            }
            return sequence + [sequence[0]]
        }
    }

    private static func bend(_ path: CGPath, isTag: Bool, row: CGFloat, phase: CGFloat) -> CGPath {
        let center: CGFloat = isTag ? 100 : 0
        let joint: CGFloat = isTag ? 52 : 49
        let reach: CGFloat = isTag ? 43 : 44
        let amplitude: CGFloat = isTag ? 5.4 : 9.1
        let spread: CGFloat = isTag ? 3.15 : 3.8
        let result = CGMutablePath()

        // Smooth falloff keeps the setting fixed and lets the tips catch up after the shoulder.
        func feather(_ point: CGPoint) -> CGPoint {
            let side: CGFloat = point.x < center ? -1 : 1
            let u = min(1, max(0, (abs(point.x - center) - joint) / reach))
            let height = isTag ? (point.y - 7) / 32 : (point.y + 42) / 77
            let delay = 0.44 * u + 0.63 * height + 0.24 * row
            let a = phase - delay
            let beat = 0.8 * sin(a) + 0.17 * sin(2 * a + 0.62) - 0.03 * cos(3 * a - 0.4)
            let flex = u * u * (3 - 2 * u)
            let curl = 0.59 * sin(a - 0.82) + 0.19 * sin(2 * a - 1.04)
            let dx = (spread * curl - 1.4 * beat) * flex
            let rise = amplitude * (1 - 0.165 * row)
            let dy = rise * (beat * flex + 0.17 * sin(a - 0.95) * u * u)
            return CGPoint(x: point.x + side * dx, y: point.y + dy)
        }
        path.applyWithBlock { element in
            let command = element.pointee
            let p = command.points
            switch command.type {
            case .moveToPoint: result.move(to: feather(p[0]))
            case .addLineToPoint: result.addLine(to: feather(p[0]))
            case .addQuadCurveToPoint: result.addQuadCurve(to: feather(p[1]), control: feather(p[0]))
            case .addCurveToPoint: result.addCurve(to: feather(p[2]), control1: feather(p[0]), control2: feather(p[1]))
            case .closeSubpath: result.closeSubpath()
            @unknown default: break
            }
        }
        return result
    }
}

// The glow is rendered once per design. Animation only changes the two layers' opacity.
@MainActor
private enum PhoenixBloom {
    private struct Pool {
        let x, y, rx, ry: CGFloat
        let rgb: UInt32
        let alpha: CGFloat

        init(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ rgb: UInt32, _ alpha: CGFloat) {
            self.x = x
            self.y = y
            self.rx = rx
            self.ry = ry
            self.rgb = rgb
            self.alpha = alpha
        }
    }

    private static let ringHaze = make(tag: false, pools: [
        Pool(-67, -18, 30, 45, 0xF9420E, 0.66),
        Pool(-78, -29, 22, 31, 0xFF6C0C, 0.52),
        Pool(-61, 4, 29, 32, 0xFD5010, 0.57),
        Pool(-46, 31, 30, 25, 0xFF4C09, 0.38),
        Pool(-28, 47, 22, 16, 0xFF7000, 0.24),
        Pool(0, -53, 39, 15, 0xFF5709, 0.5),
        Pool(0, 55, 24, 12, 0xFF7012, 0.36)
    ])

    private static let ringLight = make(tag: false, pools: [
        Pool(-77, 2, 18, 28, 0xFF680A, 0.34),
        Pool(-69, 18, 18, 15, 0xFF580B, 0.32),
        Pool(-84, -20, 11, 13, 0xFFAB13, 0.48),
        Pool(-63, 0, 15, 12, 0xFF9809, 0.34),
        Pool(-78, -37, 16, 20, 0xFF7907, 0.58),
        Pool(-68, -25, 16, 16, 0xFF9704, 0.62),
        Pool(-58, -12, 13, 14, 0xFF8B08, 0.52),
        Pool(-53, 2, 10, 15, 0xFFC325, 0.47),
        Pool(-51, 15, 12, 10, 0xFF840B, 0.37),
        Pool(-48, 26, 11, 10, 0xFF7506, 0.27),
        Pool(-41, 35, 13, 8, 0xFF7305, 0.29),
        Pool(-77, -35, 10, 11, 0xFFD33F, 0.5),
        Pool(-68, -26, 9, 8, 0xFFDC49, 0.59),
        Pool(-58, -14, 6.5, 10, 0xFFE45A, 0.64),
        Pool(-54, -2, 7, 8, 0xFFCE19, 0.67),
        Pool(-80, -38, 5, 8, 0xFFF37C, 0.71),
        Pool(-57, -11, 3.8, 5.2, 0xFFFB9F, 0.72),
        Pool(-38, -37, 7, 7, 0xFF8E15, 0.59),
        Pool(-10, -52, 13, 8, 0xFFBA17, 0.66),
        Pool(0, -55, 8, 9, 0xFFC81F, 0.55),
        Pool(0, 54, 12, 9, 0xFFA012, 0.53)
    ])

    private static let tagHaze = make(tag: true, pools: [
        Pool(29, 23, 28, 22, 0xFF5D0C, 0.8),
        Pool(47, 28, 29, 18, 0xFF5805, 0.55),
        Pool(58, 26, 34, 22, 0xF56011, 0.53),
        Pool(100, 13, 42, 13, 0xF44A06, 0.52),
        Pool(100, 41, 36, 7, 0xFF7C0C, 0.52)
    ])

    private static let tagLight = make(tag: true, pools: [
        Pool(16, 14, 15, 14, 0xFF9312, 0.67),
        Pool(26, 20, 16, 15, 0xFFA617, 0.6),
        Pool(38, 27, 18, 14, 0xFF9D04, 0.59),
        Pool(46, 31, 12, 8, 0xFF8413, 0.45),
        Pool(26, 20, 8.5, 6, 0xFFE64C, 0.65),
        Pool(36, 24, 6, 5, 0xFFF084, 0.67),
        Pool(17, 14, 6, 6, 0xFFDB41, 0.71),
        Pool(45, 28, 4, 4, 0xFFDC44, 0.74),
        Pool(100, 10, 15, 8, 0xFF9010, 0.63),
        Pool(100, 10, 7, 6, 0xFFD433, 0.62)
    ])

    private static func make(tag: Bool, pools: [Pool]) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 3
        let size = tag ? CGSize(width: 200, height: 48) : CGSize(width: 196, height: 136)
        let center: CGFloat = tag ? 100 : 0
        let space = CGColorSpaceCreateDeviceRGB()
        let locations: [CGFloat] = [0, 0.21, 0.46, 0.74, 1]
        let falloff: [CGFloat] = [1, 0.77, 0.39, 0.1, 0]
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let canvas = context.cgContext
            if !tag { canvas.translateBy(x: 98, y: 68) }
            for pool in pools {
                let color = UIColor(red: CGFloat((pool.rgb >> 16) & 255) / 255,
                                    green: CGFloat((pool.rgb >> 8) & 255) / 255,
                                    blue: CGFloat(pool.rgb & 255) / 255, alpha: 1)
                let colors = falloff.map { color.withAlphaComponent($0 * pool.alpha).cgColor }
                guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray,
                                                locations: locations) else { continue }
                let positions = pool.x == center ? [center] : [pool.x, 2 * center - pool.x]
                for x in positions {
                    canvas.saveGState()
                    canvas.translateBy(x: x, y: pool.y)
                    canvas.scaleBy(x: pool.rx, y: pool.ry)
                    canvas.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                              endCenter: .zero, endRadius: 1, options: [])
                    canvas.restoreGState()
                }
            }
        }.cgImage
    }

    static func add(to parent: CALayer, tag: Bool, foreground: Bool, moving: Bool, clock: CFTimeInterval) {
        let bloom = CALayer()
        bloom.frame = parent.bounds
        bloom.contents = foreground ? (tag ? tagLight : ringLight) : (tag ? tagHaze : ringHaze)
        bloom.opacity = 0.79
        parent.addSublayer(bloom)
        guard moving else { return }
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.duration = 5.9
        pulse.keyTimes = [0, 0.17, 0.34, 0.44, 0.63, 0.82, 1]
        let levels: [Double] = foreground ? [0.75, 0.58, 0.86, 1, 0.88, 0.55, 0.75]
                                          : [0.8, 0.63, 0.9, 1, 0.78, 0.6, 0.8]
        pulse.values = levels.map { NSNumber(value: $0) }
        pulse.calculationMode = .linear
        pulse.beginTime = clock
        pulse.repeatCount = .infinity
        bloom.add(pulse, forKey: "opacity")
    }
}

// UIKit owns only the decorative layers. SwiftUI owns text, accessibility and visibility.
private struct OrnamentDrawing: UIViewRepresentable {
    let kind: Regalia
    let isTag: Bool
    let animated: Bool
    let running: Bool
    let frame: TitleFrameInfo

    func makeUIView(context: Context) -> OrnamentSurface {
        let surface = OrnamentSurface()
        surface.isUserInteractionEnabled = false
        surface.accessibilityElementsHidden = true
        surface.backgroundColor = .clear
        surface.isOpaque = false
        surface.layer.allowsGroupOpacity = false
        return surface
    }

    func updateUIView(_ view: OrnamentSurface, context: Context) {
        view.configure(kind, isTag: isTag, animated: animated, running: running, frame: frame)
    }

    static func dismantleUIView(_ view: OrnamentSurface, coordinator: ()) {
        view.clearArt()
    }
}

private final class OrnamentSurface: UIView {
    private var kind: Regalia?
    private var frameInfo: TitleFrameInfo?
    private var isTag = false
    private var animated = false
    private var running = false
    private var renderedSize = CGSize.zero
    private var renderedMotion = false
    private var isFrozen = false
    private var dirty = true

    func configure(_ kind: Regalia, isTag: Bool, animated: Bool, running: Bool, frame: TitleFrameInfo) {
        let needsRebuild = (self.kind != kind || self.isTag != isTag || self.animated != animated || frameInfo != frame)
        let runningChanged = (self.running != running)
        guard needsRebuild || runningChanged else { return }
        self.kind = kind
        self.frameInfo = frame
        self.isTag = isTag
        self.animated = animated
        self.running = running
        if needsRebuild {
            dirty = true
            setNeedsLayout()
        } else if !dirty && renderedSize == bounds.size {
            // Đóng băng / chạy lại Core Animation tại chỗ khi kéo Control Center hoặc mở sheet
            // (0 rebuild layer, 0 tính lại CGPath, 0 khựng render server).
            syncPlayback(running && renderedMotion)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            clearArt()
        } else if dirty || renderedSize != bounds.size {
            setNeedsLayout()
        } else {
            syncPlayback(running && renderedMotion)
        }
    }

    func clearArt() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.speed = 1
        layer.timeOffset = 0
        layer.beginTime = 0
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        CATransaction.commit()
        isFrozen = false
        renderedSize = .zero
        renderedMotion = false
        dirty = true
    }

    private func syncPlayback(_ shouldRun: Bool) {
        guard renderedMotion else { return }
        if shouldRun {
            guard isFrozen else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let pausedTime = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            let timeSincePause = layer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
            layer.beginTime = timeSincePause
            CATransaction.commit()
            isFrozen = false
        } else {
            guard !isFrozen else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let pausedTime = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = pausedTime
            CATransaction.commit()
            isFrozen = true
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let kind, let info = frameInfo, let window, bounds.width > 0, bounds.height > 0 else { return }
        let buildMotion = animated && !UIAccessibility.isReduceMotionEnabled
        guard dirty || renderedSize != bounds.size || renderedMotion != buildMotion else {
            syncPlayback(running && buildMotion)
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        clearArt()
        let art = kind.artwork.tinted(for: info, kind: kind)
        let h = bounds.height / (isTag ? 48 : 136)
        let transform = isTag
            ? CGAffineTransform(scaleX: bounds.width / 200, y: h)
            : CGAffineTransform(translationX: bounds.midX, y: bounds.midY).scaledBy(x: h, y: h)
        let displayScale = window.windowScene?.screen.scale ?? traitCollection.displayScale
        let clock = layer.convertTime(CACurrentMediaTime(), from: nil)
        if kind == .crown {
            PhoenixBloom.add(to: layer, tag: isTag, foreground: false, moving: buildMotion, clock: clock)
        }
        for (index, part) in (isTag ? art.tag : art.ring).enumerated() {
            if !buildMotion && part.motion.isTransient { continue }
            let shape = CAShapeLayer()
            shape.frame = bounds
            shape.contentsScale = displayScale
            shape.allowsGroupOpacity = false
            shape.path = part.path.applying(transform).cgPath
            shape.lineWidth = part.width * h
            shape.lineCap = .round
            shape.lineJoin = .round
            let colors = art.colors(part.paint).map { UIColor($0).cgColor }
            let pigment = colors.count > 1 ? UIColor.white.cgColor : colors[0]
            shape.fillColor = part.width > 0 ? nil : pigment
            shape.strokeColor = part.width > 0 ? pigment : nil
            let content: CALayer
            if colors.count > 1 {
                let gradient = CAGradientLayer()
                gradient.frame = bounds
                gradient.contentsScale = displayScale
                gradient.allowsGroupOpacity = false
                gradient.colors = colors
                gradient.startPoint = part.paint.start
                gradient.endPoint = part.paint == .diadem
                    ? CGPoint(x: 0.5, y: isTag ? 0.36 : 0.18) : part.paint.end
                if part.paint.isBloom, let box = shape.path?.boundingBoxOfPath {
                    // Use a local radial falloff. No offscreen blur or display-link work.
                    gradient.type = .radial
                    gradient.startPoint = CGPoint(x: box.midX / bounds.width, y: box.midY / bounds.height)
                    gradient.endPoint = CGPoint(x: box.maxX / bounds.width, y: box.maxY / bounds.height)
                } else {
                    gradient.mask = shape
                }
                content = gradient
            } else {
                content = shape
            }
            content.opacity = !buildMotion && part.paint == .gleam ? 0.47 : Float(part.alpha)
            if let pivot = part.pivot {
                let center = pivot.applying(transform)
                content.anchorPoint = CGPoint(x: center.x / bounds.width, y: center.y / bounds.height)
                content.position = center
            }
            layer.addSublayer(content)
            if buildMotion {
                animate(part, index: index, mask: shape, content: content, transform: transform, clock: clock)
            }
        }
        if kind == .crown {
            PhoenixBloom.add(to: layer, tag: isTag, foreground: true, moving: buildMotion, clock: clock)
        }
        renderedMotion = buildMotion
        renderedSize = bounds.size
        dirty = false
        if buildMotion && !running {
            layer.speed = 0
            layer.timeOffset = clock
            isFrozen = true
        }
    }

    // One clock per ornament. Paths are sampled only on setup or resize, never on a display-link tick.
    private func animate(_ part: FrameArt.Layer, index: Int, mask: CAShapeLayer, content: CALayer,
                         transform: CGAffineTransform, clock: CFTimeInterval) {
        func track(_ target: CALayer, _ property: String, _ seconds: Double,
                   _ times: [Double], _ values: [Any]) {
            let animation = CAKeyframeAnimation(keyPath: property)
            animation.duration = seconds
            animation.keyTimes = times.map { NSNumber(value: $0) }
            animation.values = values
            animation.calculationMode = .linear
            animation.repeatCount = .infinity
            animation.beginTime = clock
            target.add(animation, forKey: property)
        }
        func rotate(_ seconds: Double, _ times: [Double], _ degrees: [Double]) {
            track(content, "transform.rotation.z", seconds, times, degrees.map { NSNumber(value: $0 * .pi / 180) })
        }
        func zoom(_ seconds: Double, _ times: [Double], _ values: [Double]) {
            track(content, "transform.scale", seconds, times, values.map { NSNumber(value: $0) })
        }
        func pulse(_ seconds: Double, _ times: [Double], _ values: [Double]) {
            track(content, "opacity", seconds, times, values.map { NSNumber(value: $0 * part.alpha) })
        }
        func trace(_ seconds: Double, _ times: [Double], _ head: [Double], _ tail: [Double]) {
            track(mask, "strokeEnd", seconds, times, head.map { NSNumber(value: $0) })
            track(mask, "strokeStart", seconds, times, tail.map { NSNumber(value: $0) })
        }
        func lift(_ seconds: Double, _ x: CGFloat, _ y: CGFloat) {
            let mid = content.position
            let dest = CGPoint(x: mid.x + x * transform.a, y: mid.y + y * transform.d)
            track(content, "position", seconds, [0, 1], [NSValue(cgPoint: mid), NSValue(cgPoint: dest)])
        }
        func travel(_ seconds: Double, _ times: [Double], _ samples: [CGPoint]) {
            let mid = content.position
            let positions = samples.map { delta in
                NSValue(cgPoint: CGPoint(x: mid.x + delta.x * transform.a, y: mid.y + delta.y * transform.d))
            }
            track(content, "position", seconds, times, positions)
        }
        func flow(_ seconds: Double) {
            if part.motion == .flight || part.motion == .mantle || part.motion == .down {
                let curves = CrownWingCycle.frames(isTag: isTag, index: index, transform: transform)
                track(mask, "path", seconds, CrownWingCycle.times, curves)
                if part.paint == .gleam {
                    pulse(seconds, [0, 0.16, 0.31, 0.37, 0.45, 0.69, 0.88, 1],
                          [0.12, 0.15, 0.4, 0.98, 0.46, 0.11, 0.07, 0.12])
                }
                return
            }
            let times = (0...20).map { Double($0) / 20 }
            let curves: [CGPath] = times.map { time in
                deformed(part.path.cgPath, motion: part.motion, phase: CGFloat(time) * 2 * .pi, transform: transform)
            }
            track(mask, "path", seconds, times, curves)
        }
        // Build the drifting positions once, in the same coordinate space as the ornament.
        func snow(_ seconds: Double, offset: Int, direction: CGFloat, fall: CGFloat) {
            guard let path = mask.path else { return }
            let rect = path.boundingBoxOfPath
            let center = CGPoint(x: rect.midX, y: rect.midY)
            content.anchorPoint = CGPoint(x: center.x / bounds.width, y: center.y / bounds.height)
            content.position = center
            let breeze = direction * (isTag ? 3.45 : 4.15)
            var times = [Double]()
            var opacity = [Double]()
            var positions = [NSValue]()
            var rotation = [NSNumber]()
            for step in 0...24 {
                let phase = CGFloat((step + offset) % 24) / 24
                let t = min(1, phase / 0.87)
                let wave = sin(2 * CGFloat.pi * t)
                let drift = breeze * (0.63 * wave + 0.34 * sin(3.3 * CGFloat.pi * t))
                let fade = min(1, t / 0.17, (1 - t) / 0.24)
                let angle = direction * (t * 81 + wave * 8) * CGFloat.pi / 180
                let position = CGPoint(x: center.x + drift * transform.a, y: center.y + t * fall * transform.d)
                times.append(Double(step) / 24)
                opacity.append(Double(fade * (0.91 + 0.09 * cos(2 * CGFloat.pi * t))))
                positions.append(NSValue(cgPoint: position))
                rotation.append(NSNumber(value: Double(angle)))
            }
            pulse(seconds, times, opacity)
            track(content, "position", seconds, times, positions)
            track(content, "transform.rotation.z", seconds, times, rotation)
        }
        switch part.motion {
        case .still: break
        case .refraction:
            rotate(13, [0, 1], [0, 360])
        case .noon:
            rotate(18, [0, 1], [0, 360])
        case .cometTail:
            rotate(5.6, [0, 1], [0, 360])
        case .backward:
            rotate(21, [0, 1], [0, -360])
        case .mantra:
            rotate(26, [0, 1], [0, 360])
        case .flickerA:
            pulse(4.8, [0, 0.2, 0.4, 0.6, 0.8, 1], [0.4, 0.56, 1, 0.69, 0.37, 0.4])
        case .flickerB:
            pulse(5.6, [0, 0.2, 0.4, 0.6, 0.8, 1], [0.78, 0.3, 0.49, 0.76, 1, 0.78])
        case .lightOne:
            pulse(3.8, [0, 0.2, 0.4, 0.6, 0.8, 1], [0.18, 0.52, 1, 0.58, 0.2, 0.18])
        case .lightTwo:
            pulse(4.6, [0, 0.2, 0.4, 0.6, 0.8, 1], [0.9, 0.44, 0.2, 0.18, 0.51, 0.9])
        case .sail:
            rotate(6.4, [0, 0.2, 0.4, 0.6, 0.8, 1], [0, 5, 3, -3, -5, 0])
        case .pendulum:
            rotate(5.4, [0, 0.2, 0.4, 0.6, 0.8, 1], [0, -9, -5, 5, 9, 0])
        case .sun:
            zoom(5.5, [0, 0.2, 0.4, 0.6, 0.8, 1], [1, 1.08, 1.04, 0.97, 0.95, 1])
        case .moon:
            zoom(5.5, [0, 0.2, 0.4, 0.6, 0.8, 1], [1, 0.95, 0.97, 1.04, 1.08, 1])
        case .breatheJade:
            pulse(4.6, [0, 0.2, 0.4, 0.6, 0.8, 1], [0.82, 0.6, 0.8, 1, 0.95, 0.82])
            zoom(4.6, [0, 0.2, 0.4, 0.6, 0.8, 1], [1, 0.93, 1, 1.12, 1.08, 1])
        case .sparkBeat:
            zoom(2.5, [0, 0.12, 0.22, 0.3, 0.4, 0.54, 0.75, 1], [1, 1.18, 0.98, 1.11, 1, 0.96, 0.98, 1])
        case .lifeblood:
            pulse(2.5, [0, 0.12, 0.22, 0.3, 0.4, 0.54, 0.75, 1], [0.24, 1, 0.56, 0.91, 0.48, 0.2, 0.17, 0.24])
        case .shimmer:
            trace(4.7, [0, 0.08, 0.23, 0.55, 0.75, 0.9, 1], [0, 0.04, 0.28, 0.87, 1, 1, 1], [0, 0, 0.04, 0.62, 0.9, 1, 1])
        case .currents:
            trace(3.4, [0, 0.08, 0.23, 0.55, 0.75, 0.9, 1], [0, 0.04, 0.28, 0.87, 1, 1, 1], [0, 0, 0.04, 0.62, 0.9, 1, 1])
        case .streak:
            trace(2.9, [0, 0.08, 0.23, 0.55, 0.75, 0.9, 1], [0, 0.04, 0.28, 0.87, 1, 1, 1], [0, 0, 0.04, 0.62, 0.9, 1, 1])
        case .trailOfStars:
            trace(6.2, [0, 0.08, 0.23, 0.55, 0.75, 0.9, 1], [0, 0.04, 0.28, 0.87, 1, 1, 1], [0, 0, 0.04, 0.62, 0.9, 1, 1])
        case .rift:
            pulse(5.2, [0, 0.17, 0.215, 0.23, 0.28, 0.38, 0.49, 1], [0, 0, 0.68, 0.93, 0.42, 0.15, 0, 0])
        case .glyph:
            travel(5.1, [0, 0.2, 0.4, 0.6, 0.8, 1], [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 1.4), CGPoint(x: 0, y: 1), CGPoint(x: 0, y: -1), CGPoint(x: 0, y: -1.4), CGPoint(x: 0, y: 0)])
        case .floating:
            travel(6.5, [0, 0.2, 0.4, 0.6, 0.8, 1], [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: -1.6), CGPoint(x: 0, y: -1), CGPoint(x: 0, y: 1), CGPoint(x: 0, y: 1.6), CGPoint(x: 0, y: 0)])
        case .drop:
            pulse(3.6, [0, 0.15, 0.34, 0.47, 0.53, 0.72, 1], [0, 0.4, 1, 0.84, 0, 0, 0])
            travel(3.6, [0, 0.15, 0.34, 0.47, 0.53, 0.72, 1], [CGPoint(x: 0, y: -6), CGPoint(x: 0, y: -5), CGPoint(x: 0, y: -3), CGPoint(x: 0, y: 1), CGPoint(x: 0, y: 3), CGPoint(x: 0, y: 3), CGPoint(x: 0, y: 3)])
        case .pool:
            pulse(3.6, [0, 0.45, 0.52, 0.6, 0.82, 1], [0, 0, 0.9, 0.7, 0.28, 0])
            zoom(3.6, [0, 0.45, 0.52, 0.6, 0.82, 1], [0.3, 0.3, 0.4, 0.56, 0.83, 1])
        case .afterwave:
            pulse(3.6, [0, 0.57, 0.63, 0.68, 0.87, 1], [0, 0, 0.85, 0.68, 0.26, 0])
            zoom(3.6, [0, 0.57, 0.63, 0.68, 0.87, 1], [0.32, 0.32, 0.42, 0.55, 0.78, 0.89])
        case .petalA:
            pulse(6.8, [0, 0.12, 0.29, 0.5, 0.7, 0.9, 1], [0, 0.65, 0.98, 0.94, 0.75, 0.27, 0])
            rotate(6.8, [0, 0.12, 0.29, 0.5, 0.7, 0.9, 1], [-28, -9, 21, 65, 94, 138, 156])
            travel(6.8, [0, 0.12, 0.29, 0.5, 0.7, 0.9, 1], [CGPoint(x: 0, y: -4), CGPoint(x: -3, y: -2), CGPoint(x: -2, y: 1), CGPoint(x: 3, y: 6), CGPoint(x: 2, y: 11), CGPoint(x: -2, y: 16), CGPoint(x: -3, y: 19)])
        case .petalB:
            pulse(5.5, [0, 0.2, 0.42, 0.59, 0.74, 0.89, 1], [0, 0, 0.65, 1, 0.82, 0.38, 0])
            rotate(5.5, [0, 0.2, 0.42, 0.59, 0.74, 0.89, 1], [20, 6, -32, -71, -102, -134, -153])
            travel(5.5, [0, 0.2, 0.42, 0.59, 0.74, 0.89, 1], [CGPoint(x: 0, y: -5), CGPoint(x: 2, y: -3), CGPoint(x: 4, y: 1), CGPoint(x: 0, y: 4), CGPoint(x: -2, y: 8), CGPoint(x: 0, y: 13), CGPoint(x: 1, y: 16)])
        case .comet:
            pulse(4.9, [0,0.14,0.2,0.31,0.37,0.43,0.49,1], [0,0,0.91,1,0.88,0.04,0,0])
            travel(4.9, [0,0.14,0.2,0.31,0.37,0.43,0.49,1], [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0), CGPoint(x: 14, y: 0), CGPoint(x: 110, y: 0), CGPoint(x: 154, y: -5), CGPoint(x: 160, y: -8), CGPoint(x: 160, y: -8), CGPoint(x: 160, y: -8)])
        case .facet:
            pulse(5.9, [0,0.13,0.25,0.39,0.53,0.67,0.82,1], [0,0,0.78,0.52,0.86,0.08,0,0])
            travel(5.9, [0,0.13,0.25,0.39,0.53,0.67,0.82,1], [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0), CGPoint(x: 46, y: -9), CGPoint(x: 83, y: -12), CGPoint(x: 125, y: -9), CGPoint(x: 160, y: -4), CGPoint(x: 160, y: -4), CGPoint(x: 160, y: -4)])
        case .glint:
            pulse(4.7, [0,0.09,0.16,0.25,0.47,0.74,1], [0.16,0.32,1,0.51,0.14,0.1,0.16])
        case .ruby:
            pulse(5.9, [0,0.27,0.34,0.39,0.47,0.62,1], [0.08,0.08,0.38,1,0.35,0.08,0.08])
        case .edge:
            pulse(4.9, [0,0.21,0.32,0.37,0.44,0.61,1], [0.13,0.13,0.22,1,0.38,0.13,0.13])
        case .flick:
            pulse(5.3, [0,0.12,0.15,0.18,0.21,0.31,0.4,1], [0.053,0.053,0.277,0.119,0.541,0.112,0.053,0.053])
        case .frost:
            pulse(7.3, [0,0.21,0.39,0.52,0.65,0.83,1], [0.09,0.15,0.53,0.94,0.68,0.14,0.09])
        case .mist:
            pulse(6.6, [0,0.23,0.44,0.65,0.81,1], [0.37,0.8,0.64,0.29,0.21,0.37])
        case .cinder:
            pulse(2.75, [0,0.11,0.3,0.68,0.86,1], [0,0.2,0.98,0.61,0.15,0])
            lift(2.75, 4, -17)
        case .coal:
            pulse(3.52, [0,0.07,0.25,0.44,0.65,1], [0,0.69,0.83,0.37,0,0])
            lift(3.52, -3, -12)
        case .westFork:
            pulse(5.3, [0,0.104,0.123,0.147,0.163,0.177,0.196,0.23,0.279,1], [0,0,0,0.43,0.85,0.54,0.25,0,0,0])
        case .eastFork:
            pulse(5.3, [0,0.595,0.614,0.638,0.654,0.668,0.687,0.721,0.77,1], [0,0,0,0.43,0.85,0.54,0.25,0,0,0])
        case .rimPowder: snow(5.6, offset: 1, direction: 1, fall: 87)
        case .rimDrift: snow(6.3, offset: 13, direction: -1, fall: 90)
        case .rimDust: snow(4.4, offset: 6, direction: 1, fall: 23)
        case .badgePowder: snow(4.7, offset: 9, direction: -1, fall: 38)
        case .badgeDrift: snow(5.6, offset: 0, direction: 1, fall: 36)
        case .badgeDust: snow(4.3, offset: 15, direction: -1, fall: 34)
        case .gem:
            pulse(5.9, [0,0.105,0.21,0.32,0.39,0.43,0.51,0.65,0.87,1], [0.11,0.13,0.22,0.4,1,0.8,0.36,0.18,0.08,0.11])
        case .ash:
            pulse(5.9, [0,0.12,0.33,0.57,0.72,1], [0,0.25,0.96,0.48,0,0])
            travel(5.9, [0,0.12,0.33,0.57,0.72,1], [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: -1), CGPoint(x: 3, y: -5), CGPoint(x: 1, y: -11), CGPoint(x: -1, y: -15), CGPoint(x: 0, y: -15)])
        case .flare:
            pulse(5.9, [0,0.26,0.39,0.61,0.83,1], [0,0,0.28,0.8,0.16,0])
            travel(5.9, [0,0.26,0.39,0.61,0.83,1], [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 0), CGPoint(x: -1, y: -2), CGPoint(x: -2, y: -7), CGPoint(x: 1, y: -11), CGPoint(x: 2, y: -13)])
        case .blade:
            trace(4.9, [0,0.14,0.2,0.31,0.37,0.43,0.49,1], [0,0,0.08,0.67,1,1,1,1], [0,0,0,0.32,0.71,0.94,1,1])
        case .gold:
            trace(5.9, [0,0.13,0.25,0.39,0.53,0.67,0.82,1], [0,0,0.33,0.67,0.94,1,1,1], [0,0,0.05,0.4,0.7,0.91,1,1])
        case .bolt:
            trace(5.3, [0,0.11,0.145,0.2,0.24,0.34,1], [0,0,0.47,0.79,1,1,1], [0,0,0.12,0.38,0.74,1,1])
        case .flow:
            trace(7.9, [0,0.08,0.23,0.41,0.67,0.87,1], [0,0.04,0.29,0.61,0.94,1,1], [0,0,0.07,0.32,0.68,0.94,1])
        case .westLeader:
            trace(5.3, [0,0.104,0.123,0.147,0.163,0.177,0.196,0.23,0.279,1], [0,0,0.33,0.88,1,1,1,1,1,1], [0,0,0,0,0,0,0,0.15,0.96,1])
            pulse(5.3, [0,0.104,0.123,0.147,0.163,0.177,0.196,0.23,0.279,1], [0,0,0.62,1,0.72,0.91,0.52,0.15,0,0])
        case .eastLeader:
            trace(5.3, [0,0.595,0.614,0.638,0.654,0.668,0.687,0.721,0.77,1], [0,0,0.33,0.88,1,1,1,1,1,1], [0,0,0,0,0,0,0,0.15,0.96,1])
            pulse(5.3, [0,0.595,0.614,0.638,0.654,0.668,0.687,0.721,0.77,1], [0,0,0.62,1,0.72,0.91,0.52,0.15,0,0])
        case .rise: flow(2.53)
        case .flicker: flow(1.87)
        case .wave: flow(7.6)
        case .ripple: flow(5.9)
        case .flight: flow(5.9)
        case .mantle: flow(5.9)
        case .down: flow(5.9)
        }
    }

    // Anchor the root of each flame. Separate sine waves bend its tip and the inner flame.
    // Each key preserves the source path's commands so Core Animation can interpolate the curves.
    private func deformed(_ source: CGPath, motion: FrameArt.Motion, phase: CGFloat,
                          transform: CGAffineTransform) -> CGPath {
        let water = motion == .wave || motion == .ripple
        let sign: CGFloat = motion == .flicker || motion == .ripple ? -1 : 1
        let result = CGMutablePath()
        func bend(_ point: CGPoint) -> CGPoint {
            let x = point.x
            let y = point.y
            let height = isTag ? (41 - y) / 39 : (51 - y) / 82
            let weight: CGFloat = water ? 1 : pow(min(1, max(0, height)), 1.65)
            let wave = water ? x * 0.036 : y * (isTag ? 0.11 : 0.063)
            let offset = phase + sign * wave + x * 0.023
            let xAmplitude: CGFloat = water ? 2.2 : (isTag ? 5.1 : 4.6)
            let yAmplitude: CGFloat = water ? 2.5 : (isTag ? 4.6 : 8)
            let sway = sin(offset) + 0.25 * sin(2 * offset + 0.45)
            let curl = cos(phase * 2 + sign + x * 0.071 + y * 0.079)
            let lift = 0.38 * curl + 0.62 * cos(offset)
            return CGPoint(x: x + weight * xAmplitude * sway,
                           y: y + weight * yAmplitude * lift).applying(transform)
        }
        source.applyWithBlock { ptr in
            let element = ptr.pointee
            let p = element.points
            switch element.type {
            case .moveToPoint: result.move(to: bend(p[0]))
            case .addLineToPoint: result.addLine(to: bend(p[0]))
            case .addQuadCurveToPoint: result.addQuadCurve(to: bend(p[1]), control: bend(p[0]))
            case .addCurveToPoint: result.addCurve(to: bend(p[2]), control1: bend(p[0]), control2: bend(p[1]))
            case .closeSubpath: result.closeSubpath()
            @unknown default: break
            }
        }
        return result
    }
}

private extension FrameArt {
    // Kiếm Tôn
    static let sword = FrameArt("291639", "693998", "C4A6FF", "C8FBFF",
        ring: [
            Layer(.rim, width: 1.28, alpha: 0.72) { p in
                p.start(0, -51)
                p.cubic(28, -51, 51, -28, 51, 0)
                p.cubic(51, 28, 28, 51, 0, 51)
                p.cubic(-28, 51, -51, 28, -51, 0)
                p.cubic(-51, -28, -28, -51, 0, -51)
                p.closeSubpath()
            },
            Layer(.steel, alpha: 0.82) { p in
                p.start(-60, 29)
                p.cubic(-50, -37, -22, -49, 50, -51)
                p.cubic(-27, -59, -55, -34, -60, 29)
                p.closeSubpath()
                p.start(60, -29)
                p.cubic(50, 37, 22, 49, -50, 51)
                p.cubic(27, 59, 55, 34, 60, -29)
                p.closeSubpath()
            },
            Layer(.silk, width: 1.4) { p in
                p.start(-41, -37)
                p.cubic(-16, -60, 13, -60, 36, -41)
                p.start(-52, 2)
                p.quad(-51, 22, -39, 34)
                p.start(41, 37)
                p.cubic(16, 60, -13, 60, -36, 41)
                p.start(52, -2)
                p.quad(51, -22, 39, -34)
            },
            Layer(.rim, width: 1, alpha: 0.65) { p in
                p.start(-64, 18)
                p.cubic(-48, -47, -9, -59, 50, -51)
            },
            Layer(.steel) { p in
                p.start(-53, 26)
                p.line(-47, 24)
                p.line(-14, 60)
                p.line(-30, 54)
                p.closeSubpath()
            },
            Layer(.light) { p in
                p.start(-50, 27)
                p.line(-14, 60)
                p.line(-29, 52)
                p.closeSubpath()
            },
            Layer(.silk) { p in
                p.start(-54, 25)
                p.line(-64, 15)
                p.line(-60, 10)
                p.line(-48, 23)
                p.closeSubpath()
            },
            Layer(.steel) { p in
                p.start(-62, 34)
                p.quad(-48, 28, -47, 15)
                p.cubic(-41, 23, -50, 35, -62, 34)
                p.closeSubpath()
            },
            Layer(.base, width: 1.4) { p in
                p.start(-61, 17)
                p.line(-57, 14)
                p.start(-58, 21)
                p.line(-54, 18)
                p.start(-56, 24)
                p.line(-52, 21)
            },
            Layer(.rim, .glint, alpha: 0.22) { p in
                p.start(-50, 16.186)
                p.quad(-48.598, 24.598, -41.588, 26)
                p.quad(-48.598, 27.402, -50, 35.814)
                p.quad(-51.402, 27.402, -58.412, 26)
                p.quad(-51.402, 24.598, -50, 16.186)
                p.closeSubpath()
            },
            Layer(.light, .glint) { p in
                p.start(-50, 20.05)
                p.quad(-49.15, 25.15, -44.9, 26)
                p.quad(-49.15, 26.85, -50, 31.95)
                p.quad(-50.85, 26.85, -55.1, 26)
                p.quad(-50.85, 25.15, -50, 20.05)
                p.closeSubpath()
            },
            Layer(.rim, .blade, width: 4.800000000000001, alpha: 0.24) { p in
                p.start(-50, 27)
                p.line(-28, 50)
                p.line(-14, 60)
            },
            Layer(.light, .blade, width: 1.6) { p in
                p.start(-50, 27)
                p.line(-28, 50)
                p.line(-14, 60)
            },
            Layer(.rim, .edge, alpha: 0.22) { p in
                p.start(-15, 48.605)
                p.quad(-13.515, 57.515, -6.09, 59)
                p.quad(-13.515, 60.485, -15, 69.395)
                p.quad(-16.485, 60.485, -23.91, 59)
                p.quad(-16.485, 57.515, -15, 48.605)
                p.closeSubpath()
            },
            Layer(.light, .edge) { p in
                p.start(-15, 52.7)
                p.quad(-14.1, 58.1, -9.6, 59)
                p.quad(-14.1, 59.9, -15, 65.3)
                p.quad(-15.9, 59.9, -20.4, 59)
                p.quad(-15.9, 58.1, -15, 52.7)
                p.closeSubpath()
            },
            Layer(.light, .mist, width: 1.1) { p in
                p.start(2, 55)
                p.quad(49, 49, 55, -21)
            },
            Layer(.rim, .mist, alpha: 0.22) { p in
                p.start(43, -50.814)
                p.quad(44.402, -42.402, 51.412, -41)
                p.quad(44.402, -39.598, 43, -31.186)
                p.quad(41.598, -39.598, 34.588, -41)
                p.quad(41.598, -42.402, 43, -50.814)
                p.closeSubpath()
            },
            Layer(.light, .mist) { p in
                p.start(43, -46.95)
                p.quad(43.85, -41.85, 48.1, -41)
                p.quad(43.85, -40.15, 43, -35.05)
                p.quad(42.15, -40.15, 37.9, -41)
                p.quad(42.15, -41.85, 43, -46.95)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink) { p in
                p.start(5, 25)
                p.cubic(18, 8, 33, 7, 52, 7)
                p.line(151, 7)
                p.quad(179, 7, 197, 2)
                p.line(179, 24)
                p.quad(168, 35, 139, 37)
                p.line(24, 37)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.1, alpha: 0.77) { p in
                p.start(14, 18)
                p.quad(25, 7, 53, 7)
                p.line(152, 7)
                p.quad(176, 7, 196, 2)
            },
            Layer(.rim, width: 1, alpha: 0.48) { p in
                p.start(145, 12)
                p.quad(172, 12, 188, 7)
                p.line(174, 20)
            },
            Layer(.steel) { p in
                p.start(30, 35)
                p.line(165, 35)
                p.quad(185, 35, 200, 27)
                p.line(180, 40)
                p.line(31, 41)
                p.closeSubpath()
            },
            Layer(.rim) { p in
                p.start(30, 38)
                p.line(174, 37)
                p.line(196, 30)
                p.line(178, 40)
                p.line(31, 41)
                p.closeSubpath()
            },
            Layer(.light, width: 1.25) { p in
                p.start(30, 38)
                p.line(173, 37)
                p.quad(189, 34, 199, 28)
            },
            Layer(.steel) { p in
                p.start(1, 38)
                p.line(7, 33)
                p.line(12, 35)
                p.line(31, 35)
                p.line(31, 41)
                p.line(12, 41)
                p.line(7, 43)
                p.closeSubpath()
            },
            Layer(.base, width: 4) { p in
                p.start(11, 38)
                p.line(27, 38)
            },
            Layer(.rim, width: 1.2) { p in
                p.start(12, 40)
                p.line(16, 36)
                p.start(17, 40)
                p.line(21, 36)
                p.start(22, 40)
                p.line(26, 36)
            },
            Layer(.steel) { p in
                p.start(22, 46)
                p.quad(32, 41, 26, 30)
                p.line(19, 26)
                p.quad(35, 25, 36, 38)
                p.quad(35, 46, 22, 46)
                p.closeSubpath()
            },
            Layer(.base) { p in
                p.start(26, 38)
                p.line(31, 34)
                p.line(36, 38)
                p.line(31, 42)
                p.closeSubpath()
            },
            Layer(.rim, .glint, alpha: 0.22) { p in
                p.start(31, 28.991)
                p.quad(32.287, 36.713, 38.722, 38)
                p.quad(32.287, 39.287, 31, 47.009)
                p.quad(29.713, 39.287, 23.278, 38)
                p.quad(29.713, 36.713, 31, 28.991)
                p.closeSubpath()
            },
            Layer(.light, .glint) { p in
                p.start(31, 32.54)
                p.quad(31.78, 37.22, 35.68, 38)
                p.quad(31.78, 38.78, 31, 43.46)
                p.quad(30.22, 38.78, 26.32, 38)
                p.quad(30.22, 37.22, 31, 32.54)
                p.closeSubpath()
            },
            Layer(.rim, .blade, width: 6.1499999999999995, alpha: 0.24) { p in
                p.start(34, 37)
                p.line(168, 37)
                p.quad(187, 36, 199, 28)
            },
            Layer(.light, .blade, width: 2.05) { p in
                p.start(34, 37)
                p.line(168, 37)
                p.quad(187, 36, 199, 28)
            },
            Layer(.rim, .comet, alpha: 0.22) { p in
                p.start(36, 23.259)
                p.quad(37.963, 35.037, 47.778, 37)
                p.quad(37.963, 38.963, 36, 50.741)
                p.quad(34.037, 38.963, 24.222, 37)
                p.quad(34.037, 35.037, 36, 23.259)
                p.closeSubpath()
            },
            Layer(.light, .comet) { p in
                p.start(36, 28.67)
                p.quad(37.19, 35.81, 43.14, 37)
                p.quad(37.19, 38.19, 36, 45.33)
                p.quad(34.81, 38.19, 28.86, 37)
                p.quad(34.81, 35.81, 36, 28.67)
                p.closeSubpath()
            },
            Layer(.rim, .edge, alpha: 0.22) { p in
                p.start(191, 22.186)
                p.quad(192.402, 30.598, 199.412, 32)
                p.quad(192.402, 33.402, 191, 41.814)
                p.quad(189.598, 33.402, 182.588, 32)
                p.quad(189.598, 30.598, 191, 22.186)
                p.closeSubpath()
            },
            Layer(.light, .edge) { p in
                p.start(191, 26.05)
                p.quad(191.85, 31.15, 196.1, 32)
                p.quad(191.85, 32.85, 191, 37.95)
                p.quad(190.15, 32.85, 185.9, 32)
                p.quad(190.15, 31.15, 191, 26.05)
                p.closeSubpath()
            }
        ])

    // Chí Tôn
    static let crown = FrameArt("401C12", "98501C", "FFB936", "FFF0AC",
        ring: [
            Layer(.honey, width: 4.5, alpha: 0.43) { p in
                p.start(0, -52)
                p.cubic(28.7, -52, 52, -28.7, 52, 0)
                p.cubic(52, 28.7, 28.7, 52, 0, 52)
                p.cubic(-28.7, 52, -52, 28.7, -52, 0)
                p.cubic(-52, -28.7, -28.7, -52, 0, -52)
                p.closeSubpath()
            },
            Layer(.quill, width: 1.6, alpha: 0.83) { p in
                p.start(0, -52)
                p.cubic(28.7, -52, 52, -28.7, 52, 0)
                p.cubic(52, 28.7, 28.7, 52, 0, 52)
                p.cubic(-28.7, 52, -52, 28.7, -52, 0)
                p.cubic(-52, -28.7, -28.7, -52, 0, -52)
                p.closeSubpath()
            },
            Layer(.light, width: 0.85, alpha: 0.65, mirrorAt: 0) { p in
                p.start(-22, -47)
                p.cubic(-48, -39, -61, 0, -42, 28)
                p.quad(-30, 47, -7, 51)
            },
            Layer(.honey, .down, alpha: 0.51, mirrorAt: 0) { p in
                p.start(-46, 20)
                p.cubic(-45, 32, -22, 52, -12, 52)
                p.cubic(-28, 52, -35, 48, -44, 39)
                p.cubic(-50, 34, -56, 33, -61, 34)
                p.cubic(-57, 29, -56, 22, -48, 18)
                p.closeSubpath()
            },
            Layer(.honey, .flight, alpha: 0.38, mirrorAt: 0) { p in
                p.start(-53, 8)
                p.cubic(-58, -28, -87, -23, -84, -55)
                p.cubic(-88, -42, -76, -30, -87, -30)
                p.cubic(-85, -12, -96, -8, -83, 3)
                p.quad(-85, 12, -94, 13)
                p.quad(-77, 20, -67, 18)
                p.quad(-68, 21, -84, 25)
                p.quad(-69, 31, -49, 27)
                p.closeSubpath()
            },
            Layer(.honey, .flight, alpha: 0.55, mirrorAt: 0) { p in
                p.start(-50, 9)
                p.cubic(-51.83, -28.09, -77.35, -33.33, -83, -57)
                p.cubic(-83.9, -30.05, -66.45, -20.77, -50, 9)
                p.closeSubpath()
                p.start(-51, 7)
                p.cubic(-50.08, -23.88, -86.54, -26.68, -93, -44)
                p.cubic(-92.82, -21.5, -64.11, -12.32, -51, 7)
                p.closeSubpath()
                p.start(-51, 4)
                p.cubic(-58.98, -22.49, -84.22, -12.9, -95, -30)
                p.cubic(-89.54, -6, -70.87, -7.11, -51, 4)
                p.closeSubpath()
                p.start(-51, 5)
                p.cubic(-64.38, -14.59, -81.27, -4.96, -91, -17)
                p.cubic(-85.11, 2.03, -72.96, 1.02, -51, 5)
                p.closeSubpath()
                p.start(-51, 6)
                p.cubic(-67.37, -3.97, -82.77, 2, -95, -3)
                p.cubic(-84.5, 10.45, -71.23, 14.91, -51, 6)
                p.closeSubpath()
                p.start(-50, 9)
                p.cubic(-63.18, 3.56, -81.13, 15.39, -92, 10)
                p.cubic(-80.95, 23.29, -62.76, 21.18, -50, 9)
                p.closeSubpath()
                p.start(-48, 13)
                p.cubic(-62.87, 13.36, -71.41, 22.99, -87, 24)
                p.cubic(-69.42, 30.04, -58.43, 29.1, -48, 13)
                p.closeSubpath()
                p.start(-48, 17)
                p.cubic(-59.96, 23.34, -68.98, 33.74, -78, 38)
                p.cubic(-64.78, 39.74, -50.58, 36.74, -48, 17)
                p.closeSubpath()
                p.start(-44, 22)
                p.cubic(-58.08, 30.39, -57.07, 39.28, -67, 48)
                p.cubic(-52.74, 43.11, -48.42, 38.94, -44, 22)
                p.closeSubpath()
            },
            Layer(.sunGold, .flight, alpha: 0.72, mirrorAt: 0) { p in
                p.start(-50.18, 9.09)
                p.cubic(-54.6, -26.7, -79.69, -32.15, -83, -57)
                p.cubic(-84.41, -29.79, -65.14, -21.43, -50.18, 9.09)
                p.closeSubpath()
                p.start(-51.14, 4.19)
                p.cubic(-61.24, -19.58, -86.13, -10.43, -95, -30)
                p.cubic(-89.96, -5.46, -69.8, -8.49, -51.14, 4.19)
                p.closeSubpath()
                p.start(-51.05, 6.23)
                p.cubic(-68.1, -0.39, -83.39, 5.02, -95, -3)
                p.cubic(-84.64, 11.12, -70.88, 13.21, -51.05, 6.23)
                p.closeSubpath()
                p.start(-47.95, 13.19)
                p.cubic(-62.03, 16.34, -70.7, 25.52, -87, 24)
                p.cubic(-69.27, 30.6, -58.83, 27.68, -47.95, 13.19)
                p.closeSubpath()
                p.start(-43.88, 22.1)
                p.cubic(-56.25, 32.01, -55.52, 40.65, -67, 48)
                p.cubic(-52.4, 43.41, -49.29, 38.17, -43.88, 22.1)
                p.closeSubpath()
            },
            Layer(.quill, .flight, alpha: 0.56, mirrorAt: 0) { p in
                p.start(-51.17, 7.14)
                p.cubic(-52.74, -21.69, -88.79, -24.82, -93, -44)
                p.cubic(-93.32, -21.09, -62.84, -13.36, -51.17, 7.14)
                p.closeSubpath()
                p.start(-51.1, 5.19)
                p.cubic(-66, -11.63, -82.65, -2.46, -91, -17)
                p.cubic(-85.42, 2.58, -72.19, -0.39, -51.1, 5.19)
                p.closeSubpath()
                p.start(-49.99, 9.21)
                p.cubic(-63.1, 6.9, -81.07, 18.22, -92, 10)
                p.cubic(-80.93, 23.91, -62.8, 19.6, -49.99, 9.21)
                p.closeSubpath()
                p.start(-47.89, 17.16)
                p.cubic(-58.18, 25.88, -67.48, 35.89, -78, 38)
                p.cubic(-64.45, 40.21, -51.42, 35.54, -47.89, 17.16)
                p.closeSubpath()
            },
            Layer(.quill, .flight, alpha: 0.68, mirrorAt: 0) { p in
                p.start(-50.59, 9.29)
                p.cubic(-60.36, -23.82, -84.63, -29.68, -83, -57)
                p.cubic(-85.8, -29.1, -62.97, -22.52, -50.59, 9.29)
                p.closeSubpath()
                p.start(-51.56, 7.46)
                p.cubic(-58.27, -17.13, -93.52, -20.92, -93, -44)
                p.cubic(-94.64, -20, -60.76, -15.08, -51.56, 7.46)
                p.closeSubpath()
                p.start(-51.48, 4.62)
                p.cubic(-65.92, -13.52, -90.14, -5.23, -95, -30)
                p.cubic(-91.09, -4, -68.04, -10.78, -51.48, 4.62)
                p.closeSubpath()
                p.start(-51.35, 5.63)
                p.cubic(-69.39, -5.48, -85.54, 2.81, -91, -17)
                p.cubic(-86.23, 4.05, -70.91, -2.7, -51.35, 5.63)
                p.closeSubpath()
                p.start(-51.16, 6.76)
                p.cubic(-69.62, 7.05, -84.69, 11.4, -95, -3)
                p.cubic(-85, 12.9, -70.31, 10.41, -51.16, 6.76)
                p.closeSubpath()
                p.start(-49.98, 9.71)
                p.cubic(-62.93, 13.85, -80.92, 24.17, -92, 10)
                p.cubic(-80.89, 25.58, -62.86, 16.98, -49.98, 9.71)
                p.closeSubpath()
                p.start(-47.82, 13.63)
                p.cubic(-60.28, 22.54, -69.2, 30.83, -87, 24)
                p.cubic(-68.85, 32.09, -59.49, 25.34, -47.82, 13.63)
                p.closeSubpath()
                p.start(-47.62, 17.54)
                p.cubic(-54.49, 31.16, -64.31, 40.41, -78, 38)
                p.cubic(-63.56, 41.48, -52.82, 33.55, -47.62, 17.54)
                p.closeSubpath()
                p.start(-43.61, 22.34)
                p.cubic(-52.44, 35.38, -52.26, 43.54, -67, 48)
                p.cubic(-51.49, 44.22, -50.72, 36.9, -43.61, 22.34)
                p.closeSubpath()
            },
            Layer(.light, .flight, alpha: 0.44, mirrorAt: 0) { p in
                p.start(-49.7, 8.85)
                p.cubic(-55.73, -26.13, -79.85, -32.07, -83, -57)
                p.cubic(-80.38, -31.81, -56.91, -25.55, -49.7, 8.85)
                p.closeSubpath()
                p.start(-50.76, 3.68)
                p.cubic(-62.16, -18.39, -86.26, -10.26, -95, -30)
                p.cubic(-86.68, -9.7, -63.11, -17.15, -50.76, 3.68)
                p.closeSubpath()
                p.start(-50.92, 5.61)
                p.cubic(-68.4, 1.07, -83.43, 5.23, -95, -3)
                p.cubic(-83.57, 5.91, -68.71, 2.59, -50.92, 5.61)
                p.closeSubpath()
                p.start(-48.09, 12.68)
                p.cubic(-61.69, 17.56, -70.65, 25.69, -87, 24)
                p.cubic(-70.49, 26.26, -61.33, 18.83, -48.09, 12.68)
                p.closeSubpath()
                p.start(-44.2, 21.82)
                p.cubic(-55.5, 32.67, -55.42, 40.75, -67, 48)
                p.cubic(-55.07, 41.05, -54.72, 33.36, -44.2, 21.82)
                p.closeSubpath()
            },
            Layer(.honey, .mantle, alpha: 0.55, mirrorAt: 0) { p in
                p.start(-50, 12)
                p.cubic(-43.54, -15.82, -68.89, -30.37, -70, -48)
                p.cubic(-74.68, -28.44, -56.47, -11.51, -50, 12)
                p.closeSubpath()
                p.start(-51, 10)
                p.cubic(-51.11, -22.7, -70.31, -12.79, -82, -31)
                p.cubic(-75.51, -8.86, -62.7, -13.93, -51, 10)
                p.closeSubpath()
                p.start(-51, 9)
                p.cubic(-56.53, -13.59, -70.38, -8.46, -84, -16)
                p.cubic(-74.07, -3.59, -64.76, -2.72, -51, 9)
                p.closeSubpath()
                p.start(-49, 10)
                p.cubic(-58.92, -2.61, -74.43, 1.77, -84, -3)
                p.cubic(-76.64, 7.73, -63.85, 10.68, -49, 10)
                p.closeSubpath()
                p.start(-50, 14)
                p.cubic(-63.83, 5.71, -71.88, 15.01, -82, 13)
                p.cubic(-72.05, 20.63, -64.23, 18.24, -50, 14)
                p.closeSubpath()
                p.start(-48, 14)
                p.cubic(-60.18, 16.92, -69.64, 23.17, -76, 26)
                p.cubic(-67.33, 28.56, -55.02, 28.95, -48, 14)
                p.closeSubpath()
                p.start(-46, 18)
                p.cubic(-55.55, 26.17, -59.92, 27.11, -70, 34)
                p.cubic(-57.21, 31.18, -49.5, 35.24, -46, 18)
                p.closeSubpath()
            },
            Layer(.sunGold, .mantle, alpha: 0.72, mirrorAt: 0) { p in
                p.start(-50.16, 12.05)
                p.cubic(-45.99, -15, -70.96, -29.68, -70, -48)
                p.cubic(-75.13, -28.29, -55.31, -11.9, -50.16, 12.05)
                p.closeSubpath()
                p.start(-51.1, 9.13)
                p.cubic(-58.09, -11.53, -71.7, -6.71, -84, -16)
                p.cubic(-74.36, -3.21, -64.01, -3.7, -51.1, 9.13)
                p.closeSubpath()
                p.start(-50, 14.15)
                p.cubic(-63.91, 8.09, -71.94, 17.02, -82, 13)
                p.cubic(-72.06, 21.07, -64.19, 17.11, -50, 14.15)
                p.closeSubpath()
                p.start(-45.93, 18.11)
                p.cubic(-54.41, 27.89, -58.95, 28.57, -70, 34)
                p.cubic(-57, 31.5, -50.05, 34.43, -45.93, 18.11)
                p.closeSubpath()
            },
            Layer(.quill, .mantle, alpha: 0.56, mirrorAt: 0) { p in
                p.start(-51.14, 10.11)
                p.cubic(-53.3, -21.04, -72.17, -11.38, -82, -31)
                p.cubic(-75.91, -8.55, -61.66, -14.72, -51.14, 10.11)
                p.closeSubpath()
                p.start(-49.06, 10.16)
                p.cubic(-59.85, -0.09, -75.22, 3.91, -84, -3)
                p.cubic(-76.81, 8.19, -63.41, 9.48, -49.06, 10.16)
                p.closeSubpath()
                p.start(-47.94, 14.15)
                p.cubic(-59.2, 19.2, -68.81, 25.1, -76, 26)
                p.cubic(-67.15, 28.99, -55.49, 27.87, -47.94, 14.15)
                p.closeSubpath()
            },
            Layer(.quill, .mantle, alpha: 0.68, mirrorAt: 0) { p in
                p.start(-50.52, 12.17)
                p.cubic(-51.09, -13.3, -75.33, -28.22, -70, -48)
                p.cubic(-76.36, -27.88, -53.39, -12.54, -50.52, 12.17)
                p.closeSubpath()
                p.start(-51.47, 10.35)
                p.cubic(-57.87, -17.58, -76.09, -8.42, -82, -31)
                p.cubic(-77.01, -7.72, -59.94, -16.02, -51.47, 10.35)
                p.closeSubpath()
                p.start(-51.33, 9.44)
                p.cubic(-61.33, -7.25, -74.48, -3.04, -84, -16)
                p.cubic(-75.14, -2.18, -62.79, -5.31, -51.33, 9.44)
                p.closeSubpath()
                p.start(-49.2, 10.53)
                p.cubic(-61.8, 5.15, -76.89, 8.39, -84, -3)
                p.cubic(-77.28, 9.45, -62.68, 7.51, -49.2, 10.53)
                p.closeSubpath()
                p.start(-50.02, 14.5)
                p.cubic(-64.06, 13.02, -72.07, 21.26, -82, 13)
                p.cubic(-72.1, 22.26, -64.13, 15.25, -50.02, 14.5)
                p.closeSubpath()
                p.start(-47.79, 14.48)
                p.cubic(-57.17, 23.94, -67.07, 29.16, -76, 26)
                p.cubic(-66.66, 30.12, -56.25, 26.08, -47.79, 14.48)
                p.closeSubpath()
                p.start(-45.76, 18.36)
                p.cubic(-52.02, 31.47, -56.91, 31.63, -70, 34)
                p.cubic(-56.43, 32.36, -50.95, 33.08, -45.76, 18.36)
                p.closeSubpath()
            },
            Layer(.light, .mantle, alpha: 0.44, mirrorAt: 0) { p in
                p.start(-49.73, 11.91)
                p.cubic(-47, -14.67, -71.1, -29.63, -70, -48)
                p.cubic(-71.57, -29.48, -48.04, -14.32, -49.73, 11.91)
                p.closeSubpath()
                p.start(-50.83, 8.78)
                p.cubic(-58.72, -10.68, -71.79, -6.59, -84, -16)
                p.cubic(-72.09, -6.2, -59.39, -9.81, -50.83, 8.78)
                p.closeSubpath()
                p.start(-49.99, 13.74)
                p.cubic(-63.94, 9.06, -71.94, 17.16, -82, 13)
                p.cubic(-71.96, 17.61, -63.97, 10.07, -49.99, 13.74)
                p.closeSubpath()
                p.start(-46.12, 17.81)
                p.cubic(-53.94, 28.59, -58.89, 28.67, -70, 34)
                p.cubic(-58.67, 29, -53.45, 29.32, -46.12, 17.81)
                p.closeSubpath()
            },
            Layer(.honey, .down, alpha: 0.55, mirrorAt: 0) { p in
                p.start(-49, 17)
                p.cubic(-53.66, -1.52, -49.73, -9.15, -63, -23)
                p.cubic(-54.34, -7.53, -63.95, 2.08, -49, 17)
                p.closeSubpath()
                p.start(-49, 17)
                p.cubic(-47.77, -3.92, -59.81, -3.2, -69, -12)
                p.cubic(-64.3, -0.1, -57.79, 2.99, -49, 17)
                p.closeSubpath()
                p.start(-49, 16)
                p.cubic(-55.11, -0.25, -59.82, 6.8, -71, 1)
                p.cubic(-62.89, 11.31, -61.96, 9.81, -49, 16)
                p.closeSubpath()
                p.start(-46, 21)
                p.cubic(-56.88, 12.54, -57.16, 17.63, -70, 15)
                p.cubic(-58.34, 22.37, -59.53, 23.11, -46, 21)
                p.closeSubpath()
                p.start(-43, 23)
                p.cubic(-52.2, 22.8, -58.91, 21.83, -64, 29)
                p.cubic(-57.63, 26.29, -49.36, 32.76, -43, 23)
                p.closeSubpath()
                p.start(-42, 27)
                p.cubic(-45.79, 38.97, -56.85, 40.47, -57, 55)
                p.cubic(-52.84, 42.62, -36.82, 43.78, -42, 27)
                p.closeSubpath()
            },
            Layer(.sunGold, .down, alpha: 0.72, mirrorAt: 0) { p in
                p.start(-49.13, 17.04)
                p.cubic(-55.61, -0.84, -51.38, -8.57, -63, -23)
                p.cubic(-54.7, -7.41, -63.02, 1.76, -49.13, 17.04)
                p.closeSubpath()
                p.start(-49.08, 16.12)
                p.cubic(-56.41, 1.66, -60.92, 8.41, -71, 1)
                p.cubic(-63.13, 11.66, -61.35, 8.91, -49.08, 16.12)
                p.closeSubpath()
                p.start(-42.97, 23.12)
                p.cubic(-51.66, 24.68, -58.45, 23.43, -64, 29)
                p.cubic(-57.53, 26.64, -49.61, 31.86, -42.97, 23.12)
                p.closeSubpath()
            },
            Layer(.quill, .down, alpha: 0.56, mirrorAt: 0) { p in
                p.start(-49.12, 17.08)
                p.cubic(-49.67, -2.61, -61.42, -2.09, -69, -12)
                p.cubic(-64.65, 0.14, -56.89, 2.37, -49.12, 17.08)
                p.closeSubpath()
                p.start(-46.03, 21.13)
                p.cubic(-57.39, 14.54, -57.58, 19.33, -70, 15)
                p.cubic(-58.44, 22.75, -59.29, 22.16, -46.03, 21.13)
                p.closeSubpath()
                p.start(-41.89, 27.06)
                p.cubic(-44.09, 39.88, -55.41, 41.24, -57, 55)
                p.cubic(-52.52, 42.79, -37.62, 43.34, -41.89, 27.06)
                p.closeSubpath()
            },
            Layer(.quill, .down, alpha: 0.68, mirrorAt: 0) { p in
                p.start(-49.41, 17.14)
                p.cubic(-59.66, 0.58, -54.85, -7.35, -63, -23)
                p.cubic(-55.67, -7.06, -61.49, 1.22, -49.41, 17.14)
                p.closeSubpath()
                p.start(-49.4, 17.28)
                p.cubic(-53.62, 0.12, -64.8, 0.24, -69, -12)
                p.cubic(-65.6, 0.8, -55.4, 1.35, -49.4, 17.28)
                p.closeSubpath()
                p.start(-49.28, 16.4)
                p.cubic(-59.11, 5.62, -63.23, 11.81, -71, 1)
                p.cubic(-63.78, 12.61, -60.33, 7.41, -49.28, 16.4)
                p.closeSubpath()
                p.start(-46.11, 21.43)
                p.cubic(-58.43, 18.71, -58.48, 22.9, -70, 15)
                p.cubic(-58.69, 23.75, -58.9, 20.59, -46.11, 21.43)
                p.closeSubpath()
                p.start(-42.89, 23.4)
                p.cubic(-50.54, 28.61, -57.49, 26.79, -64, 29)
                p.cubic(-57.26, 27.59, -50.03, 30.38, -42.89, 23.4)
                p.closeSubpath()
                p.start(-41.64, 27.19)
                p.cubic(-40.55, 41.78, -52.39, 42.86, -57, 55)
                p.cubic(-51.67, 43.25, -38.95, 42.63, -41.64, 27.19)
                p.closeSubpath()
            },
            Layer(.light, .down, alpha: 0.44, mirrorAt: 0) { p in
                p.start(-48.79, 16.93)
                p.cubic(-56.4, -0.56, -51.49, -8.53, -63, -23)
                p.cubic(-51.86, -8.4, -57.23, -0.27, -48.79, 16.93)
                p.closeSubpath()
                p.start(-48.86, 15.79)
                p.cubic(-56.94, 2.44, -60.99, 8.52, -71, 1)
                p.cubic(-61.24, 8.89, -57.49, 3.25, -48.86, 15.79)
                p.closeSubpath()
                p.start(-43.06, 22.8)
                p.cubic(-51.44, 25.46, -58.42, 23.54, -64, 29)
                p.cubic(-58.31, 23.9, -51.21, 26.26, -43.06, 22.8)
                p.closeSubpath()
            },
            Layer(.gleam, .mantle, alpha: 0.71, mirrorAt: 0) { p in
                p.start(-51, 17)
                p.cubic(-51, -21, -77, -21, -72, -53)
                p.quad(-76, -38, -67, -30)
                p.cubic(-63, -27, -43, -4, -51, 17)
                p.closeSubpath()
                p.start(-51, 6)
                p.cubic(-53, -13, -82, -23, -87, -51)
                p.cubic(-78, -28, -56, -28, -51, 6)
                p.closeSubpath()
            },
            Layer(.light, .mantle, width: 0.91, alpha: 0.89, mirrorAt: 0) { p in
                p.start(-52, 9)
                p.cubic(-51, -16, -66, -24, -66, -36)
                p.start(-55, -9)
                p.quad(-62, -24, -74, -31)
                p.start(-70, -24)
                p.quad(-88, -32, -91, -40)
            },
            Layer(.rim, .flight, width: 0.55, alpha: 0.72, mirrorAt: 0) { p in
                p.start(-77, -17)
                p.quad(-94, -28, -90, -50)
                p.start(-91, 19)
                p.quad(-71, 23, -58, 12)
                p.start(-46, 27)
                p.cubic(-54, 39, -51, 50, -65, 53)
            },
            Layer(.quill, .down, alpha: 0.72, mirrorAt: 0) { p in
                p.start(-46, 21)
                p.cubic(-46, 36, -24, 53, -5, 53)
                p.cubic(-28, 56, -41, 42, -43, 42)
                p.quad(-37, 51, -26, 56)
                p.quad(-43, 55, -46, 21)
                p.closeSubpath()
                p.start(-47, 30)
                p.quad(-44, 43, -49, 54)
                p.quad(-39, 47, -47, 30)
                p.closeSubpath()
            },
            Layer(.light, .down, width: 0.86, alpha: 0.72, mirrorAt: 0) { p in
                p.start(-52, 10)
                p.cubic(-47, 35, -26, 51, -12, 52)
                p.start(-67, 42)
                p.quad(-57, 40, -53, 35)
            },
            Layer(.gleam, .mantle, alpha: 0.46, mirrorAt: 0) { p in
                p.start(-55, -3)
                p.cubic(-58, -22, -78, -26, -82, -42)
                p.cubic(-74, -25, -56, -28, -55, -3)
                p.closeSubpath()
                p.start(-52, 0)
                p.quad(-58, -10, -78, -14)
                p.quad(-57, -12, -52, 0)
                p.closeSubpath()
                p.start(-54, 4)
                p.cubic(-69, -4, -85, 0, -91, -11)
                p.quad(-81, -2.5, -70, -2)
                p.quad(-60, -1, -54, 4)
                p.closeSubpath()
                p.start(-53, 14)
                p.quad(-62, 20, -81, 25)
                p.quad(-60, 22, -53, 14)
                p.closeSubpath()
            },
            Layer(.gleam, .flight, alpha: 0.97, mirrorAt: 0) { p in
                p.start(-75, -34.64)
                p.quad(-74.48, -31.52, -71.88, -31)
                p.quad(-74.48, -30.48, -75, -27.36)
                p.quad(-75.52, -30.48, -78.12, -31)
                p.quad(-75.52, -31.52, -75, -34.64)
                p.closeSubpath()
            },
            Layer(.rim, width: 0.84, alpha: 0.85) { p in
                p.start(-26, -48)
                p.quad(-18, -51, -27, -61)
                p.quad(-16, -55, -11, -55)
                p.line(-13, -62)
                p.quad(-5, -55, 0, -67)
                p.quad(5, -55, 13, -62)
                p.line(11, -55)
                p.quad(16, -55, 27, -61)
                p.quad(18, -51, 26, -48)
                p.quad(0, -56, -26, -48)
                p.closeSubpath()
            },
            Layer(.diadem, alpha: 0.78) { p in
                p.start(-26, -48)
                p.quad(-18, -51, -27, -61)
                p.quad(-16, -55, -11, -55)
                p.line(-13, -62)
                p.quad(-5, -55, 0, -67)
                p.quad(5, -55, 13, -62)
                p.line(11, -55)
                p.quad(16, -55, 27, -61)
                p.quad(18, -51, 26, -48)
                p.quad(0, -56, -26, -48)
                p.closeSubpath()
            },
            Layer(.honey, alpha: 0.61) { p in
                p.start(-21, -48)
                p.quad(0, -56, 21, -48)
                p.line(17, -44)
                p.quad(0, -50, -17, -44)
                p.closeSubpath()
            },
            Layer(.light, width: 1.05, alpha: 0.82) { p in
                p.start(-21, -47)
                p.quad(0, -55, 21, -47)
                p.start(-18, -44)
                p.quad(0, -50, 18, -44)
            },
            Layer(.light, width: 0.87, alpha: 0.89) { p in
                p.start(-25, -59)
                p.quad(-18, -55, -15, -52)
                p.start(-11, -60)
                p.line(-5, -55)
                p.start(11, -60)
                p.line(5, -55)
                p.start(25, -59)
                p.quad(18, -55, 15, -52)
            },
            Layer(.rubyGold, alpha: 0.94) { p in
                p.start(0, -65)
                p.line(6, -55)
                p.line(0, -48)
                p.line(-6, -55)
                p.closeSubpath()
            },
            Layer(.ruby, alpha: 0.88) { p in
                p.start(0, -62)
                p.line(3.7, -55)
                p.line(0, -50.5)
                p.line(-3.7, -55)
                p.closeSubpath()
            },
            Layer(.light, width: 0.94) { p in
                p.start(-2.4, -55)
                p.line(0, -60)
                p.line(1.5, -56)
            },
            Layer(.quill, alpha: 0.8) { p in
                p.start(-14, 53)
                p.quad(-6, 55, 0, 48)
                p.quad(6, 55, 14, 53)
                p.quad(4, 58, 0, 64)
                p.quad(-4, 58, -14, 53)
                p.closeSubpath()
            },
            Layer(.ruby, alpha: 0.76) { p in
                p.start(-2, 55)
                p.line(0, 51)
                p.line(2, 55)
                p.line(0, 59)
                p.closeSubpath()
            },
            Layer(.rim, .gold, width: 4.1, alpha: 0.21) { p in
                p.start(-53, 11)
                p.cubic(-52, -25, -28, -52, 0, -52)
                p.cubic(27, -52, 52, -28, 53, 11)
            },
            Layer(.light, .gold, width: 1.08, alpha: 0.82) { p in
                p.start(-53, 11)
                p.cubic(-52, -25, -28, -52, 0, -52)
                p.cubic(27, -52, 52, -28, 53, 11)
            },
            Layer(.rim, .gem, alpha: 0.22) { p in
                p.start(-1, -65.26)
                p.quad(0.17999999999999994, -58.18, 6.08, -57)
                p.quad(0.17999999999999994, -55.82, -1, -48.74)
                p.quad(-2.1799999999999997, -55.82, -8.08, -57)
                p.quad(-2.1799999999999997, -58.18, -1, -65.26)
                p.closeSubpath()
            },
            Layer(.light, .gem, alpha: 0.94) { p in
                p.start(-1, -61.480000000000004)
                p.quad(-0.36, -57.64, 2.84, -57)
                p.quad(-0.36, -56.36, -1, -52.519999999999996)
                p.quad(-1.6400000000000001, -56.36, -4.84, -57)
                p.quad(-1.6400000000000001, -57.64, -1, -61.480000000000004)
                p.closeSubpath()
            },
            Layer(.rim, .glint, alpha: 0.18259999999999998, mirrorAt: 0) { p in
                p.start(-54, -6.28)
                p.quad(-52.96, -0.040000000000000036, -47.76, 1)
                p.quad(-52.96, 2.04, -54, 8.280000000000001)
                p.quad(-55.04, 2.04, -60.24, 1)
                p.quad(-55.04, -0.040000000000000036, -54, -6.28)
                p.closeSubpath()
            },
            Layer(.light, .glint, alpha: 0.7801999999999999, mirrorAt: 0) { p in
                p.start(-54, -2.9200000000000004)
                p.quad(-53.44, 0.43999999999999995, -50.64, 1)
                p.quad(-53.44, 1.56, -54, 4.92)
                p.quad(-54.56, 1.56, -57.36, 1)
                p.quad(-54.56, 0.43999999999999995, -54, -2.9200000000000004)
                p.closeSubpath()
            },
            Layer(.rim, .mist, alpha: 0.17600000000000002, mirrorAt: 0) { p in
                p.start(-37, -46.86)
                p.quad(-36.02, -40.98, -31.12, -40)
                p.quad(-36.02, -39.02, -37, -33.14)
                p.quad(-37.98, -39.02, -42.88, -40)
                p.quad(-37.98, -40.98, -37, -46.86)
                p.closeSubpath()
            },
            Layer(.light, .mist, alpha: 0.752, mirrorAt: 0) { p in
                p.start(-37, -43.71)
                p.quad(-36.47, -40.53, -33.82, -40)
                p.quad(-36.47, -39.47, -37, -36.29)
                p.quad(-37.53, -39.47, -40.18, -40)
                p.quad(-37.53, -40.53, -37, -43.71)
                p.closeSubpath()
            },
            Layer(.light, .ash) { p in
                p.start(-65, -40.31)
                p.quad(-64.67, -38.33, -63.02, -38)
                p.quad(-64.67, -37.67, -65, -35.69)
                p.quad(-65.33, -37.67, -66.98, -38)
                p.quad(-65.33, -38.33, -65, -40.31)
                p.closeSubpath()
                p.start(85, -17.61)
                p.quad(85.23, -16.23, 86.38, -16)
                p.quad(85.23, -15.77, 85, -14.39)
                p.quad(84.77, -15.77, 83.62, -16)
                p.quad(84.77, -16.23, 85, -17.61)
                p.closeSubpath()
                p.start(-83, 29.83)
                p.quad(-82.69, 31.69, -81.14, 32)
                p.quad(-82.69, 32.31, -83, 34.17)
                p.quad(-83.31, 32.31, -84.86, 32)
                p.quad(-83.31, 31.69, -83, 29.83)
                p.closeSubpath()
                p.start(47, 46.39)
                p.quad(47.23, 47.77, 48.38, 48)
                p.quad(47.23, 48.23, 47, 49.61)
                p.quad(46.77, 48.23, 45.62, 48)
                p.quad(46.77, 47.77, 47, 46.39)
                p.closeSubpath()
            },
            Layer(.rim, .flare) { p in
                p.start(68, -43.52)
                p.quad(68.36, -41.36, 70.16, -41)
                p.quad(68.36, -40.64, 68, -38.48)
                p.quad(67.64, -40.64, 65.84, -41)
                p.quad(67.64, -41.36, 68, -43.52)
                p.closeSubpath()
                p.start(-89, -0.8900000000000001)
                p.quad(-88.73, 0.73, -87.38, 1)
                p.quad(-88.73, 1.27, -89, 2.89)
                p.quad(-89.27, 1.27, -90.62, 1)
                p.quad(-89.27, 0.73, -89, -0.8900000000000001)
                p.closeSubpath()
                p.start(88, 21.759999999999998)
                p.quad(88.32, 23.68, 89.92, 24)
                p.quad(88.32, 24.32, 88, 26.240000000000002)
                p.quad(87.68, 24.32, 86.08, 24)
                p.quad(87.68, 23.68, 88, 21.759999999999998)
                p.closeSubpath()
                p.start(-42, 52.83)
                p.quad(-41.69, 54.69, -40.14, 55)
                p.quad(-41.69, 55.31, -42, 57.17)
                p.quad(-42.31, 55.31, -43.86, 55)
                p.quad(-42.31, 54.69, -42, 52.83)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.throne) { p in
                p.start(22, 24)
                p.quad(39, 12, 56, 13)
                p.quad(84, 13, 100, 10)
                p.quad(116, 13, 144, 13)
                p.quad(161, 12, 178, 24)
                p.quad(164, 41, 142, 42)
                p.line(116, 42)
                p.line(100, 46)
                p.line(84, 42)
                p.line(58, 42)
                p.quad(36, 41, 22, 24)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.17, alpha: 0.74) { p in
                p.start(39, 24)
                p.quad(41, 13, 59, 13)
                p.quad(81, 14, 100, 10)
                p.quad(119, 14, 141, 13)
                p.quad(159, 13, 161, 24)
                p.start(45, 38)
                p.quad(51, 43, 84, 42)
                p.line(100, 46)
                p.line(116, 42)
                p.quad(149, 43, 155, 38)
            },
            Layer(.light, width: 0.7, alpha: 0.68) { p in
                p.start(53, 16)
                p.quad(69, 13, 79, 15)
                p.start(121, 15)
                p.quad(131, 13, 147, 16)
                p.start(72, 40)
                p.line(88, 40)
                p.line(100, 43)
                p.line(112, 40)
                p.line(128, 40)
            },
            Layer(.honey, .flight, alpha: 0.55, mirrorAt: 100) { p in
                p.start(49, 32)
                p.cubic(39.81, 11.61, 20.12, 16.69, 10, 7)
                p.cubic(17.13, 21.35, 33.15, 22.01, 49, 32)
                p.closeSubpath()
                p.start(48, 32)
                p.cubic(39.44, 12.62, 18.84, 21.95, 4, 12)
                p.cubic(16.25, 27.65, 33.65, 25.36, 48, 32)
                p.closeSubpath()
                p.start(48, 33)
                p.cubic(35.47, 17.12, 16.11, 28.57, 4, 22)
                p.cubic(14.55, 34.81, 31.99, 31.05, 48, 33)
                p.closeSubpath()
                p.start(48, 34)
                p.cubic(34.26, 24.64, 16.2, 34.96, 7, 32)
                p.cubic(15.92, 40.65, 33.64, 37.34, 48, 34)
                p.closeSubpath()
                p.start(47, 34)
                p.cubic(35.31, 29.45, 26.48, 38.37, 14, 39)
                p.cubic(27.21, 43.2, 36.94, 40.23, 47, 34)
                p.closeSubpath()
                p.start(47, 35)
                p.cubic(38.69, 33.4, 36.01, 39.28, 25, 43)
                p.cubic(37.4, 43.11, 41.79, 41.93, 47, 35)
                p.closeSubpath()
            },
            Layer(.sunGold, .flight, alpha: 0.72, mirrorAt: 100) { p in
                p.start(48.92, 32.13)
                p.cubic(38.55, 13.58, 19.05, 18.36, 10, 7)
                p.cubic(16.9, 21.72, 33.75, 21.08, 48.92, 32.13)
                p.closeSubpath()
                p.start(47.96, 33.17)
                p.cubic(34.81, 19.76, 15.55, 30.8, 4, 22)
                p.cubic(14.43, 35.3, 32.3, 29.79, 47.96, 33.17)
                p.closeSubpath()
                p.start(47.02, 34.13)
                p.cubic(35.62, 31.49, 26.74, 40.1, 14, 39)
                p.cubic(27.27, 43.58, 36.8, 39.26, 47.02, 34.13)
                p.closeSubpath()
            },
            Layer(.quill, .flight, alpha: 0.56, mirrorAt: 100) { p in
                p.start(47.93, 32.15)
                p.cubic(38.35, 15.04, 17.91, 23.99, 4, 12)
                p.cubic(16.04, 28.1, 34.18, 24.21, 47.93, 32.15)
                p.closeSubpath()
                p.start(47.99, 34.15)
                p.cubic(34.14, 27.05, 16.1, 37, 7, 32)
                p.cubic(15.9, 41.1, 33.7, 36.2, 47.99, 34.15)
                p.closeSubpath()
                p.start(47.04, 35.1)
                p.cubic(39.28, 35.01, 36.51, 40.65, 25, 43)
                p.cubic(37.51, 43.41, 41.51, 41.17, 47.04, 35.1)
                p.closeSubpath()
            },
            Layer(.quill, .flight, alpha: 0.68, mirrorAt: 100) { p in
                p.start(48.73, 32.42)
                p.cubic(35.92, 17.68, 16.8, 21.87, 10, 7)
                p.cubic(16.27, 22.7, 34.74, 19.53, 48.73, 32.42)
                p.closeSubpath()
                p.start(47.77, 32.51)
                p.cubic(36.06, 20.06, 15.96, 28.29, 4, 12)
                p.cubic(15.5, 29.31, 35.03, 22.32, 47.77, 32.51)
                p.closeSubpath()
                p.start(47.86, 33.56)
                p.cubic(33.44, 25.25, 14.37, 35.51, 4, 22)
                p.cubic(14.1, 36.62, 32.82, 27.73, 47.86, 33.56)
                p.closeSubpath()
                p.start(47.98, 34.51)
                p.cubic(33.9, 32.05, 15.89, 41.29, 7, 32)
                p.cubic(15.84, 42.3, 33.79, 34.31, 47.98, 34.51)
                p.closeSubpath()
                p.start(47.07, 34.43)
                p.cubic(36.26, 35.74, 27.29, 43.74, 14, 39)
                p.cubic(27.42, 44.6, 36.55, 37.66, 47.07, 34.43)
                p.closeSubpath()
                p.start(47.12, 35.34)
                p.cubic(40.5, 38.38, 37.56, 43.54, 25, 43)
                p.cubic(37.81, 44.22, 41.05, 39.9, 47.12, 35.34)
                p.closeSubpath()
            },
            Layer(.light, .flight, alpha: 0.44, mirrorAt: 100) { p in
                p.start(49.14, 31.79)
                p.cubic(38.03, 14.39, 18.98, 18.47, 10, 7)
                p.cubic(18.74, 18.85, 37.5, 15.22, 49.14, 31.79)
                p.closeSubpath()
                p.start(48.07, 32.71)
                p.cubic(34.54, 20.84, 15.51, 30.96, 4, 22)
                p.cubic(15.39, 31.46, 34.26, 21.96, 48.07, 32.71)
                p.closeSubpath()
                p.start(46.97, 33.78)
                p.cubic(35.75, 32.33, 26.76, 40.22, 14, 39)
                p.cubic(26.82, 40.61, 35.88, 33.2, 46.97, 33.78)
                p.closeSubpath()
            },
            Layer(.honey, .mantle, alpha: 0.55, mirrorAt: 100) { p in
                p.start(47, 31)
                p.cubic(44.37, 13.32, 30.54, 21.23, 23, 9)
                p.cubic(26.96, 25.13, 36.39, 22.03, 47, 31)
                p.closeSubpath()
                p.start(46, 31)
                p.cubic(38.78, 17.34, 25.34, 23.49, 12, 18)
                p.cubic(23.45, 28.43, 34.56, 28.38, 46, 31)
                p.closeSubpath()
                p.start(46, 31)
                p.cubic(35.57, 21.43, 26.43, 31.56, 14, 27)
                p.cubic(25.82, 36.41, 34.22, 32.25, 46, 31)
                p.closeSubpath()
                p.start(46, 32)
                p.cubic(36.2, 30.86, 27.4, 35.88, 20, 37)
                p.cubic(28.25, 40.27, 38.09, 40.67, 46, 32)
                p.closeSubpath()
            },
            Layer(.sunGold, .mantle, alpha: 0.72, mirrorAt: 100) { p in
                p.start(46.9, 31.11)
                p.cubic(42.86, 14.98, 29.26, 22.63, 23, 9)
                p.cubic(26.68, 25.44, 37.11, 21.25, 46.9, 31.11)
                p.closeSubpath()
                p.start(45.98, 31.13)
                p.cubic(35.31, 23.48, 26.21, 33.29, 14, 27)
                p.cubic(25.78, 36.79, 34.34, 31.28, 45.98, 31.13)
                p.closeSubpath()
            },
            Layer(.quill, .mantle, alpha: 0.56, mirrorAt: 100) { p in
                p.start(45.95, 31.13)
                p.cubic(37.98, 19.43, 24.67, 25.26, 12, 18)
                p.cubic(23.3, 28.82, 34.94, 27.38, 45.95, 31.13)
                p.closeSubpath()
                p.start(46.02, 32.12)
                p.cubic(36.56, 32.72, 27.7, 37.45, 20, 37)
                p.cubic(28.31, 40.62, 37.92, 39.79, 46.02, 32.12)
                p.closeSubpath()
            },
            Layer(.quill, .mantle, alpha: 0.68, mirrorAt: 100) { p in
                p.start(46.68, 31.35)
                p.cubic(39.71, 18.41, 26.56, 25.57, 23, 9)
                p.cubic(25.93, 26.26, 38.29, 19.96, 46.68, 31.35)
                p.closeSubpath()
                p.start(45.83, 31.44)
                p.cubic(36.32, 23.78, 23.24, 28.99, 12, 18)
                p.cubic(22.9, 29.87, 35.57, 25.75, 45.83, 31.44)
                p.closeSubpath()
                p.start(45.95, 31.44)
                p.cubic(34.78, 27.75, 25.76, 36.95, 14, 27)
                p.cubic(25.65, 37.81, 34.54, 29.67, 45.95, 31.44)
                p.closeSubpath()
                p.start(46.08, 32.39)
                p.cubic(37.3, 36.59, 28.34, 40.77, 20, 37)
                p.cubic(28.49, 41.55, 37.64, 38.33, 46.08, 32.39)
                p.closeSubpath()
            },
            Layer(.light, .mantle, alpha: 0.44, mirrorAt: 100) { p in
                p.start(47.16, 30.82)
                p.cubic(42.24, 15.65, 29.17, 22.72, 23, 9)
                p.cubic(28.88, 23.04, 41.59, 16.35, 47.16, 30.82)
                p.closeSubpath()
                p.start(46.03, 30.78)
                p.cubic(35.21, 24.32, 26.2, 33.41, 14, 27)
                p.cubic(26.15, 33.8, 35.1, 25.19, 46.03, 30.78)
                p.closeSubpath()
            },
            Layer(.quill, .down, alpha: 0.77, mirrorAt: 100) { p in
                p.start(50, 32)
                p.quad(39, 31, 35, 21)
                p.cubic(36, 32, 44, 37, 54, 38)
                p.quad(45, 37, 36, 42)
                p.quad(48, 42, 54, 39)
                p.closeSubpath()
            },
            Layer(.gleam, .mantle, alpha: 0.86, mirrorAt: 100) { p in
                p.start(48, 32)
                p.cubic(31, 14, 14, 25, 9, 8)
                p.cubic(15, 22, 38, 11, 48, 32)
                p.closeSubpath()
                p.start(45, 30)
                p.cubic(29, 10, 29, 22, 25, 9)
                p.quad(25, 17, 37, 20)
                p.closeSubpath()
            },
            Layer(.light, .mantle, width: 0.77, alpha: 0.72, mirrorAt: 100) { p in
                p.start(8, 13)
                p.quad(16, 21, 25, 19)
                p.start(16, 34)
                p.quad(30, 30, 43, 32)
                p.start(50, 33)
                p.quad(36, 26, 33, 17)
                p.start(46, 37)
                p.quad(36, 43, 31, 43)
            },
            Layer(.gleam, .flight, alpha: 0.94, mirrorAt: 100) { p in
                p.start(22, 13.92)
                p.quad(22.44, 16.56, 24.64, 17)
                p.quad(22.44, 17.44, 22, 20.08)
                p.quad(21.56, 17.44, 19.36, 17)
                p.quad(21.56, 16.56, 22, 13.92)
                p.closeSubpath()
            },
            Layer(.rim, width: 0.86, alpha: 0.81) { p in
                p.start(77, 2)
                p.quad(84, 6, 89, 9)
                p.line(88, 3)
                p.quad(95, 9, 100, 0.65)
                p.quad(105, 9, 112, 3)
                p.line(111, 9)
                p.quad(116, 6, 123, 2)
                p.line(115, 16)
                p.quad(100, 11, 85, 16)
                p.closeSubpath()
            },
            Layer(.diadem, alpha: 0.81) { p in
                p.start(77, 2)
                p.quad(84, 6, 89, 9)
                p.line(88, 3)
                p.quad(95, 9, 100, 0.65)
                p.quad(105, 9, 112, 3)
                p.line(111, 9)
                p.quad(116, 6, 123, 2)
                p.line(115, 16)
                p.quad(100, 11, 85, 16)
                p.closeSubpath()
            },
            Layer(.rubyGold) { p in
                p.start(94, 9)
                p.line(100, 2)
                p.line(106, 9)
                p.line(100, 15)
                p.closeSubpath()
            },
            Layer(.ruby, alpha: 0.9) { p in
                p.start(96, 9)
                p.line(100, 4.5)
                p.line(104, 9)
                p.line(100, 13)
                p.closeSubpath()
            },
            Layer(.light, width: 0.85, alpha: 0.86) { p in
                p.start(97, 9)
                p.line(100, 6)
                p.line(101, 7)
                p.start(82, 7)
                p.line(86, 13)
                p.start(118, 7)
                p.line(114, 13)
                p.start(86, 16)
                p.quad(100, 12, 114, 16)
            },
            Layer(.rim, .gold, width: 4.1, alpha: 0.21) { p in
                p.start(45, 25)
                p.quad(46, 13, 66, 13)
                p.quad(100, 10, 134, 13)
                p.quad(155, 13, 155, 25)
            },
            Layer(.light, .gold, width: 1.08, alpha: 0.82) { p in
                p.start(45, 25)
                p.quad(46, 13, 66, 13)
                p.quad(100, 10, 134, 13)
                p.quad(155, 13, 155, 25)
            },
            Layer(.rim, .gem, alpha: 0.22) { p in
                p.start(99, -1.049999999999999)
                p.quad(100.15, 5.85, 105.9, 7)
                p.quad(100.15, 8.15, 99, 15.049999999999999)
                p.quad(97.85, 8.15, 92.1, 7)
                p.quad(97.85, 5.85, 99, -1.049999999999999)
                p.closeSubpath()
            },
            Layer(.light, .gem, alpha: 0.94) { p in
                p.start(99, 2.66)
                p.quad(99.62, 6.38, 102.72, 7)
                p.quad(99.62, 7.62, 99, 11.34)
                p.quad(98.38, 7.62, 95.28, 7)
                p.quad(98.38, 6.38, 99, 2.66)
                p.closeSubpath()
            },
            Layer(.rim, .glint, alpha: 0.20020000000000002, mirrorAt: 100) { p in
                p.start(46, 20.86)
                p.quad(47.02, 26.98, 52.12, 28)
                p.quad(47.02, 29.02, 46, 35.14)
                p.quad(44.98, 29.02, 39.88, 28)
                p.quad(44.98, 26.98, 46, 20.86)
                p.closeSubpath()
            },
            Layer(.light, .glint, alpha: 0.8553999999999999, mirrorAt: 100) { p in
                p.start(46, 24.15)
                p.quad(46.55, 27.45, 49.3, 28)
                p.quad(46.55, 28.55, 46, 31.85)
                p.quad(45.45, 28.55, 42.7, 28)
                p.quad(45.45, 27.45, 46, 24.15)
                p.closeSubpath()
            },
            Layer(.light, .ash) { p in
                p.start(14, 19.04)
                p.quad(14.28, 20.72, 15.68, 21)
                p.quad(14.28, 21.28, 14, 22.96)
                p.quad(13.72, 21.28, 12.32, 21)
                p.quad(13.72, 20.72, 14, 19.04)
                p.closeSubpath()
                p.start(163, 21.9)
                p.quad(163.3, 23.7, 164.8, 24)
                p.quad(163.3, 24.3, 163, 26.1)
                p.quad(162.7, 24.3, 161.2, 24)
                p.quad(162.7, 23.7, 163, 21.9)
                p.closeSubpath()
            },
            Layer(.light, .flare) { p in
                p.start(33, 19.18)
                p.quad(33.26, 20.74, 34.56, 21)
                p.quad(33.26, 21.26, 33, 22.82)
                p.quad(32.74, 21.26, 31.44, 21)
                p.quad(32.74, 20.74, 33, 19.18)
                p.closeSubpath()
                p.start(189, 16.18)
                p.quad(189.26, 17.74, 190.56, 18)
                p.quad(189.26, 18.26, 189, 19.82)
                p.quad(188.74, 18.26, 187.44, 18)
                p.quad(188.74, 17.74, 189, 16.18)
                p.closeSubpath()
            }
        ])

    // Phần Thiên Hỏa Diễm
    static let ember = FrameArt("4A101C", "AA2D25", "FF8045", "FFDF85",
        ring: [
            Layer(.rim, width: 1.28, alpha: 0.72) { p in
                p.start(0, -51)
                p.cubic(28, -51, 51, -28, 51, 0)
                p.cubic(51, 28, 28, 51, 0, 51)
                p.cubic(-28, 51, -51, 28, -51, 0)
                p.cubic(-51, -28, -28, -51, 0, -51)
                p.closeSubpath()
            },
            Layer(.silk) { p in
                p.start(-6, 54)
                p.cubic(-55, 56, -71, 6, -49, -24)
                p.cubic(-65, 14, -31, 47, -6, 54)
                p.closeSubpath()
                p.start(-39, -34)
                p.cubic(-24, -59, 11, -63, 42, -32)
                p.quad(0, -71, -39, -34)
                p.closeSubpath()
                p.start(0, 55)
                p.cubic(40, 43, 53, 16, 49, -15)
                p.quad(66, 28, 23, 49)
                p.closeSubpath()
            },
            Layer(.fire, .rise) { p in
                p.start(-27, 48)
                p.cubic(-53, 43, -70, 23, -62, -8)
                p.quad(-60, 9, -53, 10)
                p.quad(-60, -17, -39, -41)
                p.cubic(-51, -17, -41, -22, -49, 2)
                p.cubic(-55, 24, -33, 39, -27, 48)
                p.closeSubpath()
            },
            Layer(.fire, .flicker) { p in
                p.start(-2, 54)
                p.cubic(28, 49, 63, 19, 48, -26)
                p.quad(61, -15, 56, 4)
                p.quad(67, -8, 61, -26)
                p.cubic(79, 15, 48, 58, -2, 54)
                p.closeSubpath()
            },
            Layer(.heat, .rise) { p in
                p.start(-35, 44)
                p.quad(-64, 27, -58, 1)
                p.quad(-68, 18, -51, 36)
                p.quad(-60, 30, -62, 27)
                p.quad(-56, 43, -35, 44)
                p.closeSubpath()
                p.start(28, 46)
                p.quad(49, 39, 57, 16)
                p.quad(60, 28, 50, 37)
                p.quad(63, 26, 64, 14)
                p.quad(66, 40, 28, 46)
                p.closeSubpath()
            },
            Layer(.fire, .flicker) { p in
                p.start(-42, 40)
                p.quad(-28, 53, -5, 50)
                p.quad(-13, 56, -21, 55)
                p.quad(-7, 62, 13, 53)
                p.quad(-3, 70, -42, 40)
                p.closeSubpath()
            },
            Layer(.light, .mist, width: 1.8) { p in
                p.start(-50, 26)
                p.quad(-39, 49, -13, 54)
                p.start(27, 46)
                p.quad(47, 34, 51, 17)
            },
            Layer(.rim, .cinder, alpha: 0.22) { p in
                p.start(-58, -20.851)
                p.quad(-57.307, -16.693, -53.842, -16)
                p.quad(-57.307, -15.307, -58, -11.149000000000001)
                p.quad(-58.693, -15.307, -62.158, -16)
                p.quad(-58.693, -16.693, -58, -20.851)
                p.closeSubpath()
            },
            Layer(.light, .cinder) { p in
                p.start(-58, -18.94)
                p.quad(-57.58, -16.42, -55.48, -16)
                p.quad(-57.58, -15.58, -58, -13.06)
                p.quad(-58.42, -15.58, -60.52, -16)
                p.quad(-58.42, -16.42, -58, -18.94)
                p.closeSubpath()
            },
            Layer(.rim, .coal, alpha: 0.22) { p in
                p.start(56, -22.656)
                p.quad(56.808, -17.808, 60.848, -17)
                p.quad(56.808, -16.192, 56, -11.344)
                p.quad(55.192, -16.192, 51.152, -17)
                p.quad(55.192, -17.808, 56, -22.656)
                p.closeSubpath()
            },
            Layer(.light, .coal) { p in
                p.start(56, -20.43)
                p.quad(56.49, -17.49, 58.94, -17)
                p.quad(56.49, -16.51, 56, -13.57)
                p.quad(55.51, -16.51, 53.06, -17)
                p.quad(55.51, -17.49, 56, -20.43)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink) { p in
                p.start(7, 17)
                p.quad(17, 24, 19, 12)
                p.quad(42, 5, 110, 9)
                p.quad(150, 10, 165, 4)
                p.quad(165, 8, 163, 9)
                p.quad(185, 7, 193, 24)
                p.quad(194, 39, 161, 40)
                p.quad(122, 45, 52, 40)
                p.quad(12, 45, 7, 17)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.4, alpha: 0.68) { p in
                p.start(20, 12)
                p.quad(50, 5, 96, 9)
                p.cubic(138, 12, 150, 9, 168, 4)
                p.start(15, 39)
                p.quad(99, 43, 164, 40)
            },
            Layer(.fire, .rise) { p in
                p.start(44, 40)
                p.quad(9, 48, 4, 29)
                p.quad(1, 20, 10, 11)
                p.quad(6, 21, 13, 23)
                p.quad(9, 11, 24, 2)
                p.quad(18, 10, 24, 18)
                p.quad(31, 24, 22, 33)
                p.quad(25, 24, 18, 22)
                p.quad(15, 39, 44, 40)
                p.closeSubpath()
            },
            Layer(.fire, .flicker) { p in
                p.start(154, 41)
                p.cubic(178, 37, 183, 25, 179, 14)
                p.quad(188, 17, 187, 28)
                p.quad(196, 21, 190, 4)
                p.quad(210, 28, 184, 38)
                p.quad(176, 42, 154, 41)
                p.closeSubpath()
            },
            Layer(.heat, .flicker) { p in
                p.start(34, 41)
                p.cubic(14, 40, 12, 32, 15, 23)
                p.quad(7, 30, 13, 35)
                p.quad(7, 32, 6, 25)
                p.quad(4, 42, 34, 41)
                p.closeSubpath()
                p.start(170, 41)
                p.quad(187, 38, 193, 25)
                p.quad(195, 39, 170, 41)
                p.closeSubpath()
            },
            Layer(.light, .mist, width: 1.35) { p in
                p.start(21, 39)
                p.quad(36, 44, 70, 41)
                p.start(142, 41)
                p.quad(182, 44, 189, 30)
            },
            Layer(.rim, .cinder, alpha: 0.22) { p in
                p.start(13, 14.763)
                p.quad(13.891, 20.109, 18.346, 21)
                p.quad(13.891, 21.891, 13, 27.237000000000002)
                p.quad(12.109, 21.891, 7.654, 21)
                p.quad(12.109, 20.109, 13, 14.763)
                p.closeSubpath()
            },
            Layer(.light, .cinder) { p in
                p.start(13, 17.22)
                p.quad(13.54, 20.46, 16.240000000000002, 21)
                p.quad(13.54, 21.54, 13, 24.78)
                p.quad(12.46, 21.54, 9.76, 21)
                p.quad(12.46, 20.46, 13, 17.22)
                p.closeSubpath()
            },
            Layer(.rim, .coal, alpha: 0.22) { p in
                p.start(185, 14.687000000000001)
                p.quad(185.759, 19.241, 189.554, 20)
                p.quad(185.759, 20.759, 185, 25.313)
                p.quad(184.241, 20.759, 180.446, 20)
                p.quad(184.241, 19.241, 185, 14.687000000000001)
                p.closeSubpath()
            },
            Layer(.light, .coal) { p in
                p.start(185, 16.78)
                p.quad(185.46, 19.54, 187.76, 20)
                p.quad(185.46, 20.46, 185, 23.22)
                p.quad(184.54, 20.46, 182.24, 20)
                p.quad(184.54, 19.54, 185, 16.78)
                p.closeSubpath()
            }
        ])

    // Cực Quang
    static let aurora = FrameArt("003932", "087963", "69DEB5", "E4FFD6",
        ring: [
            Layer(.rim, width: 1.28, alpha: 0.72) { p in
                p.start(0, -51)
                p.cubic(28, -51, 51, -28, 51, 0)
                p.cubic(51, 28, 28, 51, 0, 51)
                p.cubic(-28, 51, -51, 28, -51, 0)
                p.cubic(-51, -28, -28, -51, 0, -51)
                p.closeSubpath()
            },
            Layer(.silk, .wave) { p in
                p.start(-57, 10)
                p.cubic(-64, -41, -7, -68, 33, -43)
                p.cubic(-29, -79, -57, -30, -57, 10)
                p.closeSubpath()
                p.start(-48, 23)
                p.cubic(-25, 66, 50, 62, 54, -11)
                p.cubic(72, 43, -20, 81, -48, 23)
                p.closeSubpath()
            },
            Layer(.rim, .ripple, alpha: 0.65) { p in
                p.start(-52, -13)
                p.quad(-68, 16, -33, 38)
                p.quad(-63, 28, -52, -13)
                p.closeSubpath()
                p.start(10, -52)
                p.cubic(33, -63, 34, -45, 60, -42)
                p.quad(49, -38, 40, -44)
                p.quad(59, -22, 53, 4)
                p.quad(47, -42, 10, -52)
                p.closeSubpath()
            },
            Layer(.rim, .wave, width: 1.4) { p in
                p.start(-62, 6)
                p.cubic(-60, 68, 46, 85, 63, 7)
                p.start(-56, -25)
                p.quad(-35, -60, 0, -59)
            },
            Layer(.rim, .flow, width: 4.5, alpha: 0.24) { p in
                p.start(-62, 6)
                p.cubic(-60, 68, 46, 85, 63, 7)
            },
            Layer(.light, .flow, width: 1.5) { p in
                p.start(-62, 6)
                p.cubic(-60, 68, 46, 85, 63, 7)
            },
            Layer(.rim, .mist, alpha: 0.22) { p in
                p.start(53, -39.088)
                p.quad(54.584, -29.584, 62.504000000000005, -28)
                p.quad(54.584, -26.416, 53, -16.912)
                p.quad(51.416, -26.416, 43.495999999999995, -28)
                p.quad(51.416, -29.584, 53, -39.088)
                p.closeSubpath()
            },
            Layer(.light, .mist) { p in
                p.start(53, -34.72)
                p.quad(53.96, -28.96, 58.76, -28)
                p.quad(53.96, -27.04, 53, -21.28)
                p.quad(52.04, -27.04, 47.24, -28)
                p.quad(52.04, -28.96, 53, -34.72)
                p.closeSubpath()
            },
            Layer(.rim, .glint, alpha: 0.22) { p in
                p.start(-49, 29.489)
                p.quad(-47.927, 35.927, -42.562, 37)
                p.quad(-47.927, 38.073, -49, 44.510999999999996)
                p.quad(-50.073, 38.073, -55.438, 37)
                p.quad(-50.073, 35.927, -49, 29.489)
                p.closeSubpath()
            },
            Layer(.light, .glint) { p in
                p.start(-49, 32.45)
                p.quad(-48.35, 36.35, -45.1, 37)
                p.quad(-48.35, 37.65, -49, 41.55)
                p.quad(-49.65, 37.65, -52.9, 37)
                p.quad(-49.65, 36.35, -49, 32.45)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink) { p in
                p.start(3, 27)
                p.quad(13, 1, 59, 8)
                p.quad(136, 11, 197, 5)
                p.quad(181, 41, 146, 40)
                p.quad(64, 38, 3, 44)
                p.quad(11, 38, 3, 27)
                p.closeSubpath()
            },
            Layer(.silk, .wave) { p in
                p.start(3, 34)
                p.quad(17, 2, 68, 8)
                p.cubic(34, 13, 17, 11, 3, 34)
                p.closeSubpath()
                p.start(111, 40)
                p.quad(184, 38, 197, 9)
                p.quad(191, 47, 111, 40)
                p.closeSubpath()
            },
            Layer(.rim, .ripple, width: 1.6) { p in
                p.start(4, 27)
                p.cubic(33, -6, 83, 20, 150, 8)
                p.quad(187, 1, 196, 4)
                p.start(18, 43)
                p.quad(38, 36, 113, 42)
            },
            Layer(.rim, .mist, alpha: 0.22) { p in
                p.start(20, 12.338000000000001)
                p.quad(21.666, 22.334, 29.996, 24)
                p.quad(21.666, 25.666, 20, 35.662)
                p.quad(18.334, 25.666, 10.004000000000001, 24)
                p.quad(18.334, 22.334, 20, 12.338000000000001)
                p.closeSubpath()
            },
            Layer(.light, .mist) { p in
                p.start(20, 16.93)
                p.quad(21.01, 22.99, 26.060000000000002, 24)
                p.quad(21.01, 25.01, 20, 31.07)
                p.quad(18.99, 25.01, 13.94, 24)
                p.quad(18.99, 22.99, 20, 16.93)
                p.closeSubpath()
            },
            Layer(.rim, .flow, width: 4.199999999999999, alpha: 0.24) { p in
                p.start(15, 41)
                p.cubic(49, 33, 153, 57, 191, 24)
            },
            Layer(.light, .flow, width: 1.4) { p in
                p.start(15, 41)
                p.cubic(49, 33, 153, 57, 191, 24)
            }
        ])

    // Cửu Thiên Lôi Kiếp
    static let storm = FrameArt("151744", "4430A9", "6495FF", "86F8FF",
        ring: [
            Layer(.rim, width: 1.28, alpha: 0.72) { p in
                p.start(0, -51)
                p.cubic(28, -51, 51, -28, 51, 0)
                p.cubic(51, 28, 28, 51, 0, 51)
                p.cubic(-28, 51, -51, 28, -51, 0)
                p.cubic(-51, -28, -28, -51, 0, -51)
                p.closeSubpath()
            },
            Layer(.silk, width: 2.6) { p in
                p.start(-43, -33)
                p.quad(-12, -71, 34, -42)
                p.start(49, -20)
                p.quad(62, 4, 44, 30)
                p.start(43, 33)
                p.quad(12, 71, -34, 42)
                p.start(-49, 20)
                p.quad(-62, -4, -44, -30)
            },
            Layer(.silk) { p in
                p.start(-65, 2)
                p.line(-43, -32)
                p.line(-48, -16)
                p.line(-37, -20)
                p.line(-58, 12)
                p.line(-53, -2)
                p.closeSubpath()
                p.start(65, -2)
                p.line(43, 32)
                p.line(48, 16)
                p.line(37, 20)
                p.line(58, -12)
                p.line(53, 2)
                p.closeSubpath()
            },
            Layer(.light, .flick) { p in
                p.start(-24, 48)
                p.line(-10, 56)
                p.line(-3, 52)
                p.line(14, 61)
                p.line(31, 45)
                p.line(15, 55)
                p.line(-2, 49)
                p.line(-9, 52)
                p.closeSubpath()
                p.start(24, -48)
                p.line(10, -56)
                p.line(3, -52)
                p.line(-14, -61)
                p.line(-31, -45)
                p.line(-15, -55)
                p.line(2, -49)
                p.line(9, -52)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.2) { p in
                p.start(-59, 23)
                p.line(-47, 29)
                p.line(-49, 34)
                p.line(-26, 48)
                p.start(-57, -11)
                p.line(-62, -22)
                p.line(-53, -25)
                p.line(-46, -45)
                p.line(-29, -41)
                p.start(59, -23)
                p.line(47, -29)
                p.line(49, -34)
                p.line(26, -48)
                p.start(57, 11)
                p.line(62, 22)
                p.line(53, 25)
                p.line(46, 45)
                p.line(29, 41)
            },
            Layer(.rim, .bolt, width: 5.25, alpha: 0.10079999999999999) { p in
                p.start(-47, -35)
                p.line(-56, -22)
                p.line(-49, -22)
                p.line(-63, -2)
                p.line(-52, -8)
                p.line(-56, 10)
            },
            Layer(.light, .bolt, width: 1.75, alpha: 0.42) { p in
                p.start(-47, -35)
                p.line(-56, -22)
                p.line(-49, -22)
                p.line(-63, -2)
                p.line(-52, -8)
                p.line(-56, 10)
            },
            Layer(.rim, .flick, alpha: 0.22) { p in
                p.start(53, -22.549999999999997)
                p.quad(54.65, -12.65, 62.9, -11)
                p.quad(54.65, -9.35, 53, 0.5499999999999989)
                p.quad(51.35, -9.35, 43.1, -11)
                p.quad(51.35, -12.65, 53, -22.549999999999997)
                p.closeSubpath()
            },
            Layer(.light, .flick) { p in
                p.start(53, -18)
                p.quad(54, -12, 59, -11)
                p.quad(54, -10, 53, -4)
                p.quad(52, -10, 47, -11)
                p.quad(52, -12, 53, -18)
                p.closeSubpath()
            },
            Layer(.rim, .westLeader, width: 6.5, alpha: 0.135) { p in
                p.start(-7, -55)
                p.line(-12.069, -55.489)
                p.line(-22, -62)
                p.line(-24.982, -59.344)
                p.line(-25, -53)
                p.line(-29.627, -51.173)
                p.line(-35, -54)
                p.line(-35.605, -49.928)
                p.line(-33, -47)
                p.line(-42.193, -43.846)
                p.line(-49, -45)
                p.line(-49.878, -41.661)
                p.line(-45, -37)
                p.line(-49.033, -33.266)
                p.line(-58, -31)
                p.line(-57.579, -25.71)
                p.line(-53, -21)
                p.line(-56.4, -13.362)
                p.line(-63, -9)
                p.line(-59.337, -6.185)
                p.line(-56, -7)
                p.line(-55.864, -1.408)
                p.line(-62, 10)
                p.line(-58.061, 10.578)
                p.line(-54, 6)
                p.line(-55.037, 14.046)
                p.line(-60, 23)
                p.line(-54.347, 28.814)
                p.line(-47, 31)
            },
            Layer(.light, .westLeader, width: 2.85, alpha: 0.33) { p in
                p.start(-7, -55)
                p.line(-12.069, -55.489)
                p.line(-22, -62)
                p.line(-24.982, -59.344)
                p.line(-25, -53)
                p.line(-29.627, -51.173)
                p.line(-35, -54)
                p.line(-35.605, -49.928)
                p.line(-33, -47)
                p.line(-42.193, -43.846)
                p.line(-49, -45)
                p.line(-49.878, -41.661)
                p.line(-45, -37)
                p.line(-49.033, -33.266)
                p.line(-58, -31)
                p.line(-57.579, -25.71)
                p.line(-53, -21)
                p.line(-56.4, -13.362)
                p.line(-63, -9)
                p.line(-59.337, -6.185)
                p.line(-56, -7)
                p.line(-55.864, -1.408)
                p.line(-62, 10)
                p.line(-58.061, 10.578)
                p.line(-54, 6)
                p.line(-55.037, 14.046)
                p.line(-60, 23)
                p.line(-54.347, 28.814)
                p.line(-47, 31)
            },
            Layer(.white, .westLeader, width: 1.3) { p in
                p.start(-7, -55)
                p.line(-12.069, -55.489)
                p.line(-22, -62)
                p.line(-24.982, -59.344)
                p.line(-25, -53)
                p.line(-29.627, -51.173)
                p.line(-35, -54)
                p.line(-35.605, -49.928)
                p.line(-33, -47)
                p.line(-42.193, -43.846)
                p.line(-49, -45)
                p.line(-49.878, -41.661)
                p.line(-45, -37)
                p.line(-49.033, -33.266)
                p.line(-58, -31)
                p.line(-57.579, -25.71)
                p.line(-53, -21)
                p.line(-56.4, -13.362)
                p.line(-63, -9)
                p.line(-59.337, -6.185)
                p.line(-56, -7)
                p.line(-55.864, -1.408)
                p.line(-62, 10)
                p.line(-58.061, 10.578)
                p.line(-54, 6)
                p.line(-55.037, 14.046)
                p.line(-60, 23)
                p.line(-54.347, 28.814)
                p.line(-47, 31)
            },
            Layer(.light, .westFork, width: 1.02, alpha: 0.96) { p in
                p.start(-25, -53)
                p.line(-28.285, -54.162)
                p.line(-34, -60)
                p.line(-38.128, -59.735)
                p.line(-44, -56)
                p.start(-49, -45)
                p.line(-53.28, -44.441)
                p.line(-58, -47)
                p.line(-58.037, -42.613)
                p.line(-56, -39)
                p.line(-60.038, -34.959)
                p.line(-64, -34)
                p.start(-53, -21)
                p.line(-50.565, -20.163)
                p.line(-46, -23)
                p.line(-43, -19)
                p.start(-58, -31)
                p.line(-58.93, -27.806)
                p.line(-63, -24)
                p.line(-61, -19)
                p.line(-64.189, -17.184)
                p.line(-66, -13)
                p.start(-56, -7)
                p.line(-51.538, -5.624)
                p.line(-49, -2)
                p.line(-51.247, 2.453)
                p.line(-51, 6)
                p.start(-60, 23)
                p.line(-64, 27)
                p.line(-61.283, 28.192)
                p.line(-58, 34)
            },
            Layer(.rim, .eastLeader, width: 6.5, alpha: 0.135) { p in
                p.start(34, -47)
                p.line(38.576, -46.467)
                p.line(47, -40)
                p.line(44, -35)
                p.line(48.326, -30.982)
                p.line(58, -29)
                p.line(57.654, -24.596)
                p.line(53, -22)
                p.line(57.752, -16.961)
                p.line(64, -15)
                p.line(62.206, -7.558)
                p.line(58, -4)
                p.line(58.129, -0.649)
                p.line(64, 2)
                p.line(61.917, 6.487)
                p.line(55, 11)
                p.line(56.451, 16.541)
                p.line(62, 21)
                p.line(57.077, 23.782)
                p.line(52, 22)
                p.line(49.147, 28.186)
                p.line(50, 33)
                p.line(46.677, 35.808)
                p.line(37, 36)
                p.line(36.893, 40.127)
                p.line(42, 44)
                p.line(35.467, 47.823)
                p.line(26, 49)
                p.line(22.093, 53.411)
                p.line(22, 59)
                p.line(11.327, 58.235)
                p.line(5, 54)
            },
            Layer(.light, .eastLeader, width: 2.85, alpha: 0.33) { p in
                p.start(34, -47)
                p.line(38.576, -46.467)
                p.line(47, -40)
                p.line(44, -35)
                p.line(48.326, -30.982)
                p.line(58, -29)
                p.line(57.654, -24.596)
                p.line(53, -22)
                p.line(57.752, -16.961)
                p.line(64, -15)
                p.line(62.206, -7.558)
                p.line(58, -4)
                p.line(58.129, -0.649)
                p.line(64, 2)
                p.line(61.917, 6.487)
                p.line(55, 11)
                p.line(56.451, 16.541)
                p.line(62, 21)
                p.line(57.077, 23.782)
                p.line(52, 22)
                p.line(49.147, 28.186)
                p.line(50, 33)
                p.line(46.677, 35.808)
                p.line(37, 36)
                p.line(36.893, 40.127)
                p.line(42, 44)
                p.line(35.467, 47.823)
                p.line(26, 49)
                p.line(22.093, 53.411)
                p.line(22, 59)
                p.line(11.327, 58.235)
                p.line(5, 54)
            },
            Layer(.white, .eastLeader, width: 1.3) { p in
                p.start(34, -47)
                p.line(38.576, -46.467)
                p.line(47, -40)
                p.line(44, -35)
                p.line(48.326, -30.982)
                p.line(58, -29)
                p.line(57.654, -24.596)
                p.line(53, -22)
                p.line(57.752, -16.961)
                p.line(64, -15)
                p.line(62.206, -7.558)
                p.line(58, -4)
                p.line(58.129, -0.649)
                p.line(64, 2)
                p.line(61.917, 6.487)
                p.line(55, 11)
                p.line(56.451, 16.541)
                p.line(62, 21)
                p.line(57.077, 23.782)
                p.line(52, 22)
                p.line(49.147, 28.186)
                p.line(50, 33)
                p.line(46.677, 35.808)
                p.line(37, 36)
                p.line(36.893, 40.127)
                p.line(42, 44)
                p.line(35.467, 47.823)
                p.line(26, 49)
                p.line(22.093, 53.411)
                p.line(22, 59)
                p.line(11.327, 58.235)
                p.line(5, 54)
            },
            Layer(.light, .eastFork, width: 1.02, alpha: 0.96) { p in
                p.start(53, -22)
                p.line(50.294, -21.84)
                p.line(45, -25)
                p.line(43, -20)
                p.start(58, -4)
                p.line(56.193, -6.872)
                p.line(51, -9)
                p.line(51.537, -5.515)
                p.line(49, -2)
                p.start(55, 11)
                p.line(49.918, 12.055)
                p.line(46, 15)
                p.line(46, 21)
                p.start(64, 2)
                p.line(65.864, 5.948)
                p.line(65, 9)
                p.line(61, 12)
                p.start(52, 22)
                p.line(53.349, 25.139)
                p.line(60, 29)
                p.line(58.223, 32.333)
                p.line(53, 36)
                p.start(42, 44)
                p.line(41.643, 47.434)
                p.line(44, 51)
                p.line(39.397, 54.429)
                p.line(34, 55)
                p.start(26, 49)
                p.line(20.416, 46.176)
                p.line(16, 46)
                p.line(13, 51)
            }
        ],
        tag: [
            Layer(.ink) { p in
                p.start(6, 20)
                p.line(14, 10)
                p.line(60, 6)
                p.line(112, 9)
                p.line(139, 6)
                p.line(194, 11)
                p.line(188, 30)
                p.line(182, 38)
                p.line(133, 41)
                p.line(81, 39)
                p.line(32, 42)
                p.line(3, 38)
                p.closeSubpath()
            },
            Layer(.light) { p in
                p.start(25, 11)
                p.line(10, 25)
                p.line(17, 25)
                p.line(12, 37)
                p.line(27, 20)
                p.line(19, 21)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.45, alpha: 0.8) { p in
                p.start(0, 36)
                p.line(14, 16)
                p.line(10, 16)
                p.line(24, 4)
                p.line(41, 9)
                p.start(141, 9)
                p.line(156, 2)
                p.line(164, 8)
                p.line(176, 4)
                p.line(199, 15)
                p.line(191, 21)
                p.line(198, 26)
                p.line(177, 43)
                p.line(161, 39)
            },
            Layer(.light, .flick, width: 1.2) { p in
                p.start(13, 31)
                p.line(5, 36)
                p.line(14, 44)
                p.line(32, 39)
                p.start(182, 8)
                p.line(189, 3)
                p.line(197, 6)
                p.start(156, 42)
                p.line(146, 38)
                p.line(133, 42)
            },
            Layer(.rim, .bolt, width: 5.4, alpha: 0.10079999999999999) { p in
                p.start(19, 13)
                p.line(6, 26)
                p.line(16, 24)
                p.line(9, 38)
                p.line(18, 44)
                p.line(35, 39)
                p.line(62, 42)
                p.line(76, 40)
                p.line(104, 41)
                p.line(131, 39)
                p.line(152, 42)
                p.line(176, 41)
                p.line(197, 26)
                p.line(192, 20)
                p.line(199, 14)
                p.line(177, 4)
                p.line(162, 9)
            },
            Layer(.light, .bolt, width: 1.8, alpha: 0.42) { p in
                p.start(19, 13)
                p.line(6, 26)
                p.line(16, 24)
                p.line(9, 38)
                p.line(18, 44)
                p.line(35, 39)
                p.line(62, 42)
                p.line(76, 40)
                p.line(104, 41)
                p.line(131, 39)
                p.line(152, 42)
                p.line(176, 41)
                p.line(197, 26)
                p.line(192, 20)
                p.line(199, 14)
                p.line(177, 4)
                p.line(162, 9)
            },
            Layer(.rim, .westLeader, width: 6.5, alpha: 0.135) { p in
                p.start(97, 8)
                p.line(90.575, 7.433)
                p.line(76, 2)
                p.line(70.901, 3.322)
                p.line(64, 9)
                p.line(60.313, 8.056)
                p.line(58, 4)
                p.line(49.332, 5.948)
                p.line(42, 10)
                p.line(33.102, 7.147)
                p.line(28, 3)
                p.line(25.421, 4.219)
                p.line(24, 10)
                p.line(20.111, 10.466)
                p.line(14, 8)
                p.line(8.39, 14.283)
                p.line(4, 24)
                p.line(7.546, 20.924)
                p.line(12, 21)
                p.line(5.612, 30.459)
                p.line(3, 38)
                p.line(6.134, 35.745)
                p.line(15, 35)
                p.line(12.374, 37.346)
                p.line(12, 43)
                p.line(22.359, 40.037)
                p.line(36, 39)
                p.line(42.572, 43.882)
                p.line(50, 46)
                p.line(57.616, 40.957)
                p.line(64, 40)
            },
            Layer(.light, .westLeader, width: 2.85, alpha: 0.33) { p in
                p.start(97, 8)
                p.line(90.575, 7.433)
                p.line(76, 2)
                p.line(70.901, 3.322)
                p.line(64, 9)
                p.line(60.313, 8.056)
                p.line(58, 4)
                p.line(49.332, 5.948)
                p.line(42, 10)
                p.line(33.102, 7.147)
                p.line(28, 3)
                p.line(25.421, 4.219)
                p.line(24, 10)
                p.line(20.111, 10.466)
                p.line(14, 8)
                p.line(8.39, 14.283)
                p.line(4, 24)
                p.line(7.546, 20.924)
                p.line(12, 21)
                p.line(5.612, 30.459)
                p.line(3, 38)
                p.line(6.134, 35.745)
                p.line(15, 35)
                p.line(12.374, 37.346)
                p.line(12, 43)
                p.line(22.359, 40.037)
                p.line(36, 39)
                p.line(42.572, 43.882)
                p.line(50, 46)
                p.line(57.616, 40.957)
                p.line(64, 40)
            },
            Layer(.white, .westLeader, width: 1.3) { p in
                p.start(97, 8)
                p.line(90.575, 7.433)
                p.line(76, 2)
                p.line(70.901, 3.322)
                p.line(64, 9)
                p.line(60.313, 8.056)
                p.line(58, 4)
                p.line(49.332, 5.948)
                p.line(42, 10)
                p.line(33.102, 7.147)
                p.line(28, 3)
                p.line(25.421, 4.219)
                p.line(24, 10)
                p.line(20.111, 10.466)
                p.line(14, 8)
                p.line(8.39, 14.283)
                p.line(4, 24)
                p.line(7.546, 20.924)
                p.line(12, 21)
                p.line(5.612, 30.459)
                p.line(3, 38)
                p.line(6.134, 35.745)
                p.line(15, 35)
                p.line(12.374, 37.346)
                p.line(12, 43)
                p.line(22.359, 40.037)
                p.line(36, 39)
                p.line(42.572, 43.882)
                p.line(50, 46)
                p.line(57.616, 40.957)
                p.line(64, 40)
            },
            Layer(.light, .westFork, width: 1.02, alpha: 0.96) { p in
                p.start(64, 9)
                p.line(61.099, 10.931)
                p.line(53, 12)
                p.line(51.084, 9.423)
                p.line(46, 8)
                p.start(28, 3)
                p.line(23.027, 4.028)
                p.line(17, 2)
                p.line(13.075, 4.889)
                p.line(11, 9)
                p.start(12, 21)
                p.line(16.787, 17.464)
                p.line(21, 17)
                p.line(18.99, 18.963)
                p.line(19, 25)
                p.line(25, 23)
                p.start(15, 35)
                p.line(18.732, 35.455)
                p.line(24, 39)
                p.line(27.11, 37.71)
                p.line(29, 34)
                p.start(36, 39)
                p.line(35.22, 43.336)
                p.line(32, 46)
                p.line(25.707, 43.738)
                p.line(21, 44)
                p.start(76, 2)
                p.line(80.005, 3.614)
                p.line(87, 11)
                p.line(91.502, 12.104)
                p.line(99, 10)
            },
            Layer(.rim, .eastLeader, width: 6.5, alpha: 0.135) { p in
                p.start(111, 7)
                p.line(115.955, 4.649)
                p.line(129, 3)
                p.line(130.276, 5.922)
                p.line(135, 8)
                p.line(142.944, 4.219)
                p.line(154, 3)
                p.line(156.742, 7.468)
                p.line(161, 10)
                p.line(168.072, 5.164)
                p.line(174, 4)
                p.line(174.874, 7.186)
                p.line(181, 11)
                p.line(186.236, 8.709)
                p.line(196, 8)
                p.line(191.241, 13.452)
                p.line(188, 22)
                p.line(192.68, 18.889)
                p.line(198, 19)
                p.line(191.085, 27.173)
                p.line(188, 34)
                p.line(193, 38)
                p.line(187.92, 41.101)
                p.line(174, 44)
                p.line(172.061, 40.502)
                p.line(166, 38)
                p.line(158.062, 42.225)
                p.line(147, 45)
                p.line(143.058, 41.177)
                p.line(138, 40)
                p.line(128.861, 43.377)
                p.line(122, 43)
            },
            Layer(.light, .eastLeader, width: 2.85, alpha: 0.33) { p in
                p.start(111, 7)
                p.line(115.955, 4.649)
                p.line(129, 3)
                p.line(130.276, 5.922)
                p.line(135, 8)
                p.line(142.944, 4.219)
                p.line(154, 3)
                p.line(156.742, 7.468)
                p.line(161, 10)
                p.line(168.072, 5.164)
                p.line(174, 4)
                p.line(174.874, 7.186)
                p.line(181, 11)
                p.line(186.236, 8.709)
                p.line(196, 8)
                p.line(191.241, 13.452)
                p.line(188, 22)
                p.line(192.68, 18.889)
                p.line(198, 19)
                p.line(191.085, 27.173)
                p.line(188, 34)
                p.line(193, 38)
                p.line(187.92, 41.101)
                p.line(174, 44)
                p.line(172.061, 40.502)
                p.line(166, 38)
                p.line(158.062, 42.225)
                p.line(147, 45)
                p.line(143.058, 41.177)
                p.line(138, 40)
                p.line(128.861, 43.377)
                p.line(122, 43)
            },
            Layer(.white, .eastLeader, width: 1.3) { p in
                p.start(111, 7)
                p.line(115.955, 4.649)
                p.line(129, 3)
                p.line(130.276, 5.922)
                p.line(135, 8)
                p.line(142.944, 4.219)
                p.line(154, 3)
                p.line(156.742, 7.468)
                p.line(161, 10)
                p.line(168.072, 5.164)
                p.line(174, 4)
                p.line(174.874, 7.186)
                p.line(181, 11)
                p.line(186.236, 8.709)
                p.line(196, 8)
                p.line(191.241, 13.452)
                p.line(188, 22)
                p.line(192.68, 18.889)
                p.line(198, 19)
                p.line(191.085, 27.173)
                p.line(188, 34)
                p.line(193, 38)
                p.line(187.92, 41.101)
                p.line(174, 44)
                p.line(172.061, 40.502)
                p.line(166, 38)
                p.line(158.062, 42.225)
                p.line(147, 45)
                p.line(143.058, 41.177)
                p.line(138, 40)
                p.line(128.861, 43.377)
                p.line(122, 43)
            },
            Layer(.light, .eastFork, width: 1.02, alpha: 0.96) { p in
                p.start(135, 8)
                p.line(137.576, 8.205)
                p.line(142, 12)
                p.line(146.787, 11.761)
                p.line(154, 8)
                p.start(154, 3)
                p.line(161.757, 0.655)
                p.line(172, 1)
                p.line(173.797, 4.353)
                p.line(177, 6)
                p.start(181, 11)
                p.line(177.618, 14.997)
                p.line(174, 16)
                p.line(179, 18)
                p.start(188, 22)
                p.line(185.021, 21.842)
                p.line(180, 26)
                p.line(179.935, 29.306)
                p.line(177, 34)
                p.start(188, 34)
                p.line(184.319, 31.864)
                p.line(179, 32)
                p.line(176.252, 35.774)
                p.line(172, 37)
                p.start(166, 38)
                p.line(161.58, 42.06)
                p.line(160, 46)
                p.line(157.104, 45.991)
                p.line(152, 42)
            }
        ])

    // Băng Tinh
    static let frost = FrameArt("092443", "165A88", "62C4FF", "CBFFFF",
        ring: [
            Layer(.rim, width: 1.28, alpha: 0.72) { p in
                p.start(0, -51)
                p.cubic(28, -51, 51, -28, 51, 0)
                p.cubic(51, 28, 28, 51, 0, 51)
                p.cubic(-28, 51, -51, 28, -51, 0)
                p.cubic(-51, -28, -28, -51, 0, -51)
                p.closeSubpath()
            },
            Layer(.silk, width: 2.8) { p in
                p.start(-45, -31)
                p.line(-18, -53)
                p.line(15, -53)
                p.line(47, -28)
                p.line(54, 6)
                p.line(39, 38)
                p.line(8, 55)
                p.line(-23, 51)
                p.line(-49, 25)
                p.line(-54, -5)
                p.closeSubpath()
            },
            Layer(.steel, width: 2.3) { p in
                p.start(-56, -34)
                p.line(-39, -23)
                p.start(-48, -29)
                p.line(-48, -37)
                p.start(-48, -29)
                p.line(-56, -26)
                p.start(-60, -20)
                p.line(-46, -28)
                p.line(-48, -44)
                p.start(-61, -42)
                p.line(-55, -31)
                p.line(-63, -29)
                p.start(56, 34)
                p.line(39, 23)
                p.start(48, 29)
                p.line(48, 37)
                p.start(48, 29)
                p.line(56, 26)
                p.start(60, 20)
                p.line(46, 28)
                p.line(48, 44)
                p.start(61, 42)
                p.line(55, 31)
                p.line(63, 29)
            },
            Layer(.steel) { p in
                p.start(-16, -53)
                p.line(-6, -61)
                p.line(0, -52)
                p.line(-7, -45)
                p.closeSubpath()
                p.start(-2, -57)
                p.line(6, -66)
                p.line(13, -54)
                p.line(6, -47)
                p.closeSubpath()
                p.start(15, -54)
                p.line(24, -59)
                p.line(28, -48)
                p.closeSubpath()
                p.start(16, 53)
                p.line(6, 61)
                p.line(0, 52)
                p.line(7, 45)
                p.closeSubpath()
                p.start(2, 57)
                p.line(-6, 66)
                p.line(-13, 54)
                p.line(-6, 47)
                p.closeSubpath()
                p.start(-15, 54)
                p.line(-24, 59)
                p.line(-28, 48)
                p.closeSubpath()
            },
            Layer(.light, width: 1.25) { p in
                p.start(-8, -51)
                p.line(-6, -60)
                p.line(-2, -54)
                p.start(-24, -58)
                p.line(-22, -51)
                p.line(-15, -52)
                p.start(8, -51)
                p.line(6, -60)
                p.line(2, -54)
                p.start(24, -58)
                p.line(22, -51)
                p.line(15, -52)
            },
            Layer(.rim, .frost, alpha: 0.22) { p in
                p.start(-56, -2.5139999999999993)
                p.quad(-54.498, 6.498, -46.988, 8)
                p.quad(-54.498, 9.502, -56, 18.514)
                p.quad(-57.502, 9.502, -65.012, 8)
                p.quad(-57.502, 6.498, -56, -2.5139999999999993)
                p.closeSubpath()
            },
            Layer(.light, .frost) { p in
                p.start(-56, 1.63)
                p.quad(-55.09, 7.09, -50.54, 8)
                p.quad(-55.09, 8.91, -56, 14.370000000000001)
                p.quad(-56.91, 8.91, -61.46, 8)
                p.quad(-56.91, 7.09, -56, 1.63)
                p.closeSubpath()
            },
            Layer(.rim, .glint, alpha: 0.22) { p in
                p.start(39, -46.120999999999995)
                p.quad(40.303, -38.303, 46.818, -37)
                p.quad(40.303, -35.697, 39, -27.879)
                p.quad(37.697, -35.697, 31.182000000000002, -37)
                p.quad(37.697, -38.303, 39, -46.120999999999995)
                p.closeSubpath()
            },
            Layer(.light, .glint) { p in
                p.start(39, -42.53)
                p.quad(39.79, -37.79, 43.74, -37)
                p.quad(39.79, -36.21, 39, -31.47)
                p.quad(38.21, -36.21, 34.26, -37)
                p.quad(38.21, -37.79, 39, -42.53)
                p.closeSubpath()
            },
            Layer(.rim, .flow, width: 4.199999999999999, alpha: 0.24) { p in
                p.start(-49, 25)
                p.line(-23, 51)
                p.line(8, 55)
                p.line(39, 38)
                p.line(54, 6)
            },
            Layer(.light, .flow, width: 1.4) { p in
                p.start(-49, 25)
                p.line(-23, 51)
                p.line(8, 55)
                p.line(39, 38)
                p.line(54, 6)
            },
            Layer(.ice, .rimPowder, width: 2.67, alpha: 0.25) { p in
                p.start(-57, -43)
                p.line(-57, -49.5)
                p.start(-58.56, -48.07)
                p.line(-57, -46.315)
                p.line(-55.44, -48.07)
                p.start(-57, -43)
                p.line(-51.371, -46.25)
                p.start(-53.389, -46.886)
                p.line(-54.129, -44.657)
                p.line(-51.829, -44.184)
                p.start(-57, -43)
                p.line(-51.371, -39.75)
                p.start(-51.829, -41.816)
                p.line(-54.129, -41.343)
                p.line(-53.389, -39.114)
                p.start(-57, -43)
                p.line(-57, -36.5)
                p.start(-55.44, -37.93)
                p.line(-57, -39.685)
                p.line(-58.56, -37.93)
                p.start(-57, -43)
                p.line(-62.629, -39.75)
                p.start(-60.611, -39.114)
                p.line(-59.871, -41.343)
                p.line(-62.171, -41.816)
                p.start(-57, -43)
                p.line(-62.629, -46.25)
                p.start(-62.171, -44.184)
                p.line(-59.871, -44.657)
                p.line(-60.611, -46.886)
            },
            Layer(.white, .rimPowder, width: 1.27) { p in
                p.start(-57, -43)
                p.line(-57, -49.5)
                p.start(-58.56, -48.07)
                p.line(-57, -46.315)
                p.line(-55.44, -48.07)
                p.start(-57, -43)
                p.line(-51.371, -46.25)
                p.start(-53.389, -46.886)
                p.line(-54.129, -44.657)
                p.line(-51.829, -44.184)
                p.start(-57, -43)
                p.line(-51.371, -39.75)
                p.start(-51.829, -41.816)
                p.line(-54.129, -41.343)
                p.line(-53.389, -39.114)
                p.start(-57, -43)
                p.line(-57, -36.5)
                p.start(-55.44, -37.93)
                p.line(-57, -39.685)
                p.line(-58.56, -37.93)
                p.start(-57, -43)
                p.line(-62.629, -39.75)
                p.start(-60.611, -39.114)
                p.line(-59.871, -41.343)
                p.line(-62.171, -41.816)
                p.start(-57, -43)
                p.line(-62.629, -46.25)
                p.start(-62.171, -44.184)
                p.line(-59.871, -44.657)
                p.line(-60.611, -46.886)
            },
            Layer(.ice, .rimDrift, width: 2.67, alpha: 0.2375) { p in
                p.start(57, -48)
                p.line(57, -54.1)
                p.start(55.536, -52.758)
                p.line(57, -51.111)
                p.line(58.464, -52.758)
                p.start(57, -48)
                p.line(62.283, -51.05)
                p.start(60.389, -51.647)
                p.line(59.694, -49.556)
                p.line(61.853, -49.111)
                p.start(57, -48)
                p.line(62.283, -44.95)
                p.start(61.853, -46.889)
                p.line(59.694, -46.444)
                p.line(60.389, -44.353)
                p.start(57, -48)
                p.line(57, -41.9)
                p.start(58.464, -43.242)
                p.line(57, -44.889)
                p.line(55.536, -43.242)
                p.start(57, -48)
                p.line(51.717, -44.95)
                p.start(53.611, -44.353)
                p.line(54.306, -46.444)
                p.line(52.147, -46.889)
                p.start(57, -48)
                p.line(51.717, -51.05)
                p.start(52.147, -49.111)
                p.line(54.306, -49.556)
                p.line(53.611, -51.647)
            },
            Layer(.white, .rimDrift, width: 1.27, alpha: 0.95) { p in
                p.start(57, -48)
                p.line(57, -54.1)
                p.start(55.536, -52.758)
                p.line(57, -51.111)
                p.line(58.464, -52.758)
                p.start(57, -48)
                p.line(62.283, -51.05)
                p.start(60.389, -51.647)
                p.line(59.694, -49.556)
                p.line(61.853, -49.111)
                p.start(57, -48)
                p.line(62.283, -44.95)
                p.start(61.853, -46.889)
                p.line(59.694, -46.444)
                p.line(60.389, -44.353)
                p.start(57, -48)
                p.line(57, -41.9)
                p.start(58.464, -43.242)
                p.line(57, -44.889)
                p.line(55.536, -43.242)
                p.start(57, -48)
                p.line(51.717, -44.95)
                p.start(53.611, -44.353)
                p.line(54.306, -46.444)
                p.line(52.147, -46.889)
                p.start(57, -48)
                p.line(51.717, -51.05)
                p.start(52.147, -49.111)
                p.line(54.306, -49.556)
                p.line(53.611, -51.647)
            },
            Layer(.ice, .rimDust, width: 2.45, alpha: 0.1925) { p in
                p.start(45, -56)
                p.line(45, -60.2)
                p.start(43.992, -59.276)
                p.line(45, -58.142)
                p.line(46.008, -59.276)
                p.start(45, -56)
                p.line(48.637, -58.1)
                p.start(47.333, -58.511)
                p.line(46.855, -57.071)
                p.line(48.341, -56.765)
                p.start(45, -56)
                p.line(48.637, -53.9)
                p.start(48.341, -55.235)
                p.line(46.855, -54.929)
                p.line(47.333, -53.489)
                p.start(45, -56)
                p.line(45, -51.8)
                p.start(46.008, -52.724)
                p.line(45, -53.858)
                p.line(43.992, -52.724)
                p.start(45, -56)
                p.line(41.363, -53.9)
                p.start(42.667, -53.489)
                p.line(43.145, -54.929)
                p.line(41.659, -55.235)
                p.start(45, -56)
                p.line(41.363, -58.1)
                p.start(41.659, -56.765)
                p.line(43.145, -57.071)
                p.line(42.667, -58.511)
            },
            Layer(.white, .rimDust, width: 1.05, alpha: 0.77) { p in
                p.start(45, -56)
                p.line(45, -60.2)
                p.start(43.992, -59.276)
                p.line(45, -58.142)
                p.line(46.008, -59.276)
                p.start(45, -56)
                p.line(48.637, -58.1)
                p.start(47.333, -58.511)
                p.line(46.855, -57.071)
                p.line(48.341, -56.765)
                p.start(45, -56)
                p.line(48.637, -53.9)
                p.start(48.341, -55.235)
                p.line(46.855, -54.929)
                p.line(47.333, -53.489)
                p.start(45, -56)
                p.line(45, -51.8)
                p.start(46.008, -52.724)
                p.line(45, -53.858)
                p.line(43.992, -52.724)
                p.start(45, -56)
                p.line(41.363, -53.9)
                p.start(42.667, -53.489)
                p.line(43.145, -54.929)
                p.line(41.659, -55.235)
                p.start(45, -56)
                p.line(41.363, -58.1)
                p.start(41.659, -56.765)
                p.line(43.145, -57.071)
                p.line(42.667, -58.511)
            }
        ],
        tag: [
            Layer(.ink) { p in
                p.start(4, 14)
                p.line(27, 6)
                p.line(175, 6)
                p.line(195, 15)
                p.line(189, 35)
                p.line(169, 42)
                p.line(25, 42)
                p.line(6, 35)
                p.closeSubpath()
            },
            Layer(.steel) { p in
                p.start(3, 14)
                p.line(13, 9)
                p.line(21, 22)
                p.line(12, 36)
                p.closeSubpath()
                p.start(17, 8)
                p.line(27, 3)
                p.line(24, 15)
                p.closeSubpath()
                p.start(197, 14)
                p.line(187, 9)
                p.line(179, 22)
                p.line(188, 36)
                p.closeSubpath()
                p.start(183, 8)
                p.line(173, 3)
                p.line(176, 15)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.3) { p in
                p.start(12, 36)
                p.line(24, 41)
                p.line(93, 42)
                p.start(108, 6)
                p.line(174, 6)
                p.line(187, 10)
                p.start(24, 16)
                p.line(43, 6)
            },
            Layer(.light, .frost) { p in
                p.start(4, 14)
                p.line(14, 21)
                p.line(12, 36)
                p.line(4, 14)
                p.closeSubpath()
                p.start(14, 21)
                p.line(21, 22)
                p.line(13, 10)
                p.closeSubpath()
                p.start(196, 14)
                p.line(186, 21)
                p.line(188, 36)
                p.line(196, 14)
                p.closeSubpath()
                p.start(186, 21)
                p.line(179, 22)
                p.line(187, 10)
                p.closeSubpath()
            },
            Layer(.rim, .glint, alpha: 0.22) { p in
                p.start(17, 6.836)
                p.quad(18.451999999999998, 15.548, 25.712, 17)
                p.quad(18.451999999999998, 18.451999999999998, 17, 27.164)
                p.quad(15.548, 18.451999999999998, 8.288, 17)
                p.quad(15.548, 15.548, 17, 6.836)
                p.closeSubpath()
            },
            Layer(.light, .glint) { p in
                p.start(17, 10.84)
                p.quad(17.88, 16.12, 22.28, 17)
                p.quad(17.88, 17.88, 17, 23.16)
                p.quad(16.12, 17.88, 11.719999999999999, 17)
                p.quad(16.12, 16.12, 17, 10.84)
                p.closeSubpath()
            },
            Layer(.rim, .frost, alpha: 0.22) { p in
                p.start(188, 18.262)
                p.quad(189.534, 27.466, 197.204, 29)
                p.quad(189.534, 30.534, 188, 39.738)
                p.quad(186.466, 30.534, 178.796, 29)
                p.quad(186.466, 27.466, 188, 18.262)
                p.closeSubpath()
            },
            Layer(.light, .frost) { p in
                p.start(188, 22.49)
                p.quad(188.93, 28.07, 193.58, 29)
                p.quad(188.93, 29.93, 188, 35.51)
                p.quad(187.07, 29.93, 182.42, 29)
                p.quad(187.07, 28.07, 188, 22.49)
                p.closeSubpath()
            },
            Layer(.ice, .badgePowder, width: 2.67, alpha: 0.25) { p in
                p.start(21, 5)
                p.line(21, -0.8)
                p.start(19.608, 0.476)
                p.line(21, 2.042)
                p.line(22.392, 0.476)
                p.start(21, 5)
                p.line(26.023, 2.1)
                p.start(24.222, 1.532)
                p.line(23.562, 3.521)
                p.line(25.614, 3.944)
                p.start(21, 5)
                p.line(26.023, 7.9)
                p.start(25.614, 6.056)
                p.line(23.562, 6.479)
                p.line(24.222, 8.468)
                p.start(21, 5)
                p.line(21, 10.8)
                p.start(22.392, 9.524)
                p.line(21, 7.958)
                p.line(19.608, 9.524)
                p.start(21, 5)
                p.line(15.977, 7.9)
                p.start(17.778, 8.468)
                p.line(18.438, 6.479)
                p.line(16.386, 6.056)
                p.start(21, 5)
                p.line(15.977, 2.1)
                p.start(16.386, 3.944)
                p.line(18.438, 3.521)
                p.line(17.778, 1.532)
            },
            Layer(.white, .badgePowder, width: 1.27) { p in
                p.start(21, 5)
                p.line(21, -0.8)
                p.start(19.608, 0.476)
                p.line(21, 2.042)
                p.line(22.392, 0.476)
                p.start(21, 5)
                p.line(26.023, 2.1)
                p.start(24.222, 1.532)
                p.line(23.562, 3.521)
                p.line(25.614, 3.944)
                p.start(21, 5)
                p.line(26.023, 7.9)
                p.start(25.614, 6.056)
                p.line(23.562, 6.479)
                p.line(24.222, 8.468)
                p.start(21, 5)
                p.line(21, 10.8)
                p.start(22.392, 9.524)
                p.line(21, 7.958)
                p.line(19.608, 9.524)
                p.start(21, 5)
                p.line(15.977, 7.9)
                p.start(17.778, 8.468)
                p.line(18.438, 6.479)
                p.line(16.386, 6.056)
                p.start(21, 5)
                p.line(15.977, 2.1)
                p.start(16.386, 3.944)
                p.line(18.438, 3.521)
                p.line(17.778, 1.532)
            },
            Layer(.ice, .badgeDrift, width: 2.67, alpha: 0.2425) { p in
                p.start(182, 5)
                p.line(182, -0.5)
                p.start(180.68, 0.71)
                p.line(182, 2.195)
                p.line(183.32, 0.71)
                p.start(182, 5)
                p.line(186.763, 2.25)
                p.start(185.055, 1.712)
                p.line(184.429, 3.598)
                p.line(186.375, 3.998)
                p.start(182, 5)
                p.line(186.763, 7.75)
                p.start(186.375, 6.002)
                p.line(184.429, 6.402)
                p.line(185.055, 8.288)
                p.start(182, 5)
                p.line(182, 10.5)
                p.start(183.32, 9.29)
                p.line(182, 7.805)
                p.line(180.68, 9.29)
                p.start(182, 5)
                p.line(177.237, 7.75)
                p.start(178.945, 8.288)
                p.line(179.571, 6.403)
                p.line(177.625, 6.002)
                p.start(182, 5)
                p.line(177.237, 2.25)
                p.start(177.625, 3.998)
                p.line(179.571, 3.597)
                p.line(178.945, 1.712)
            },
            Layer(.white, .badgeDrift, width: 1.27, alpha: 0.97) { p in
                p.start(182, 5)
                p.line(182, -0.5)
                p.start(180.68, 0.71)
                p.line(182, 2.195)
                p.line(183.32, 0.71)
                p.start(182, 5)
                p.line(186.763, 2.25)
                p.start(185.055, 1.712)
                p.line(184.429, 3.598)
                p.line(186.375, 3.998)
                p.start(182, 5)
                p.line(186.763, 7.75)
                p.start(186.375, 6.002)
                p.line(184.429, 6.402)
                p.line(185.055, 8.288)
                p.start(182, 5)
                p.line(182, 10.5)
                p.start(183.32, 9.29)
                p.line(182, 7.805)
                p.line(180.68, 9.29)
                p.start(182, 5)
                p.line(177.237, 7.75)
                p.start(178.945, 8.288)
                p.line(179.571, 6.403)
                p.line(177.625, 6.002)
                p.start(182, 5)
                p.line(177.237, 2.25)
                p.start(177.625, 3.998)
                p.line(179.571, 3.597)
                p.line(178.945, 1.712)
            },
            Layer(.ice, .badgeDust, width: 2.45, alpha: 0.1775) { p in
                p.start(191, 4)
                p.line(191, 0.7)
                p.start(190.208, 1.426)
                p.line(191, 2.317)
                p.line(191.792, 1.426)
                p.start(191, 4)
                p.line(193.858, 2.35)
                p.start(192.833, 2.027)
                p.line(192.458, 3.159)
                p.line(193.625, 3.399)
                p.start(191, 4)
                p.line(193.858, 5.65)
                p.start(193.625, 4.601)
                p.line(192.458, 4.841)
                p.line(192.833, 5.973)
                p.start(191, 4)
                p.line(191, 7.3)
                p.start(191.792, 6.574)
                p.line(191, 5.683)
                p.line(190.208, 6.574)
                p.start(191, 4)
                p.line(188.142, 5.65)
                p.start(189.167, 5.973)
                p.line(189.542, 4.842)
                p.line(188.375, 4.601)
                p.start(191, 4)
                p.line(188.142, 2.35)
                p.start(188.375, 3.399)
                p.line(189.542, 3.159)
                p.line(189.167, 2.027)
            },
            Layer(.white, .badgeDust, width: 1.05, alpha: 0.71) { p in
                p.start(191, 4)
                p.line(191, 0.7)
                p.start(190.208, 1.426)
                p.line(191, 2.317)
                p.line(191.792, 1.426)
                p.start(191, 4)
                p.line(193.858, 2.35)
                p.start(192.833, 2.027)
                p.line(192.458, 3.159)
                p.line(193.625, 3.399)
                p.start(191, 4)
                p.line(193.858, 5.65)
                p.start(193.625, 4.601)
                p.line(192.458, 4.841)
                p.line(192.833, 5.973)
                p.start(191, 4)
                p.line(191, 7.3)
                p.start(191.792, 6.574)
                p.line(191, 5.683)
                p.line(190.208, 6.574)
                p.start(191, 4)
                p.line(188.142, 5.65)
                p.start(189.167, 5.973)
                p.line(189.542, 4.842)
                p.line(188.375, 4.601)
                p.start(191, 4)
                p.line(188.142, 2.35)
                p.start(188.375, 3.399)
                p.line(189.542, 3.159)
                p.line(189.167, 2.027)
            }
        ])

    // Khởi Nguyên 20K
    static let origin = FrameArt("143630", "2E7D6B", "5BB9A8", "CEFFEC",
        ring: [
            Layer(.rim, width: 1.28, alpha: 0.72) { p in
                p.start(0, -51)
                p.cubic(28, -51, 51, -28, 51, 0)
                p.cubic(51, 28, 28, 51, 0, 51)
                p.cubic(-28, 51, -51, 28, -51, 0)
                p.cubic(-51, -28, -28, -51, 0, -51)
                p.closeSubpath()
            },
            Layer(.silk, width: 1.7) { p in
                p.start(-45, 28)
                p.cubic(-80, -33, -5, -87, 40, -36)
                p.start(52, -8)
                p.cubic(61, 36, 14, 72, -31, 44)
            },
            Layer(.light) { p in
                p.start(47, -33.55)
                p.quad(47.95, -25.95, 53.65, -25)
                p.quad(47.95, -24.05, 47, -16.45)
                p.quad(46.05, -24.05, 40.35, -25)
                p.quad(46.05, -25.95, 47, -33.55)
                p.closeSubpath()
            },
            Layer(.light) { p in
                p.start(37, -38.5)
                p.quad(37.5, -34.5, 40.5, -34)
                p.quad(37.5, -33.5, 37, -29.5)
                p.quad(36.5, -33.5, 33.5, -34)
                p.quad(36.5, -34.5, 37, -38.5)
                p.closeSubpath()
            },
            Layer(.light) { p in
                p.start(-39, 30.7)
                p.quad(-38.3, 36.3, -34.1, 37)
                p.quad(-38.3, 37.7, -39, 43.3)
                p.quad(-39.7, 37.7, -43.9, 37)
                p.quad(-39.7, 36.3, -39, 30.7)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink) { p in
                p.start(3, 24)
                p.quad(3, 6, 25, 6)
                p.line(176, 6)
                p.quad(198, 6, 198, 24)
                p.quad(198, 42, 176, 42)
                p.line(25, 42)
                p.quad(3, 42, 3, 24)
                p.closeSubpath()
            },
            Layer(.light) { p in
                p.start(16, 14.55)
                p.quad(17.05, 22.95, 23.35, 24)
                p.quad(17.05, 25.05, 16, 33.45)
                p.quad(14.95, 25.05, 8.65, 24)
                p.quad(14.95, 22.95, 16, 14.55)
                p.closeSubpath()
                p.start(26, 11.68)
                p.quad(26.48, 15.52, 29.36, 16)
                p.quad(26.48, 16.48, 26, 20.32)
                p.quad(25.52, 16.48, 22.64, 16)
                p.quad(25.52, 15.52, 26, 11.68)
                p.closeSubpath()
                p.start(185, 19.24)
                p.quad(185.64, 24.36, 189.48, 25)
                p.quad(185.64, 25.64, 185, 30.76)
                p.quad(184.36, 25.64, 180.52, 25)
                p.quad(184.36, 24.36, 185, 19.24)
                p.closeSubpath()
            }
        ])

    // Tinh Anh 30K
    static let elite = FrameArt("15254B", "5046AE", "2EA3F2", "DBF4FF",
        ring: [
            Layer(.rim, width: 1.28, alpha: 0.72) { p in
                p.start(0, -51)
                p.cubic(28, -51, 51, -28, 51, 0)
                p.cubic(51, 28, 28, 51, 0, 51)
                p.cubic(-28, 51, -51, 28, -51, 0)
                p.cubic(-51, -28, -28, -51, 0, -51)
                p.closeSubpath()
            },
            Layer(.silk) { p in
                p.start(-60, 3)
                p.quad(-50, -56, 3, -54)
                p.quad(-47, -50, -60, 3)
                p.closeSubpath()
                p.start(-45, -39)
                p.line(-37, -40)
                p.line(-34, -49)
                p.line(-30, -41)
                p.line(-23, -41)
                p.line(-29, -35)
                p.line(-28, -28)
                p.line(-35, -32)
                p.line(-42, -28)
                p.line(-40, -35)
                p.closeSubpath()
                p.start(60, -3)
                p.quad(50, 56, -3, 54)
                p.quad(47, 50, 60, -3)
                p.closeSubpath()
                p.start(45, 39)
                p.line(37, 40)
                p.line(34, 49)
                p.line(30, 41)
                p.line(23, 41)
                p.line(29, 35)
                p.line(28, 28)
                p.line(35, 32)
                p.line(42, 28)
                p.line(40, 35)
                p.closeSubpath()
            },
            Layer(.silk, width: 1.7) { p in
                p.start(-52, 12)
                p.quad(-51, 31, -32, 42)
                p.start(52, -12)
                p.quad(51, -31, 32, -42)
            },
            Layer(.light) { p in
                p.start(0, 48.34)
                p.quad(0.74, 54.26, 5.18, 55)
                p.quad(0.74, 55.74, 0, 61.66)
                p.quad(-0.74, 55.74, -5.18, 55)
                p.quad(-0.74, 54.26, 0, 48.34)
                p.closeSubpath()
            },
            Layer(.light) { p in
                p.start(0, -60.3)
                p.quad(0.7, -54.7, 4.9, -54)
                p.quad(0.7, -53.3, 0, -47.7)
                p.quad(-0.7, -53.3, -4.9, -54)
                p.quad(-0.7, -54.7, 0, -60.3)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink) { p in
                p.start(1, 24)
                p.quad(16, 7, 34, 7)
                p.line(163, 7)
                p.quad(190, 7, 199, 24)
                p.quad(181, 41, 163, 41)
                p.line(34, 41)
                p.quad(16, 41, 1, 24)
                p.closeSubpath()
            },
            Layer(.silk) { p in
                p.start(18, 13)
                p.line(21, 20)
                p.line(30, 21)
                p.line(23, 26)
                p.line(25, 34)
                p.line(18, 29)
                p.line(11, 34)
                p.line(13, 26)
                p.line(6, 21)
                p.line(15, 20)
                p.closeSubpath()
                p.start(182, 13)
                p.line(179, 20)
                p.line(170, 21)
                p.line(177, 26)
                p.line(175, 34)
                p.line(182, 29)
                p.line(189, 34)
                p.line(187, 26)
                p.line(194, 21)
                p.line(185, 20)
                p.closeSubpath()
            }
        ])

    // Chiến Binh 50 Lượt
    static let warrior = FrameArt("073849", "096681", "14B8A6", "DFFFF9",
        ring: [
            Layer(.rim, width: 1.28, alpha: 0.72) { p in
                p.start(0, -51)
                p.cubic(28, -51, 51, -28, 51, 0)
                p.cubic(51, 28, 28, 51, 0, 51)
                p.cubic(-28, 51, -51, 28, -51, 0)
                p.cubic(-51, -28, -28, -51, 0, -51)
                p.closeSubpath()
            },
            Layer(.silk, width: 2.6) { p in
                p.start(-51, -24)
                p.quad(0, -65, 51, -24)
                p.line(53, 3)
                p.quad(51, 40, 0, 62)
                p.quad(-51, 40, -53, 3)
                p.closeSubpath()
            },
            Layer(.silk) { p in
                p.start(-54, -13)
                p.line(-65, -20)
                p.line(-57, 6)
                p.line(-51, 9)
                p.closeSubpath()
                p.start(-57, 13)
                p.line(-51, 27)
                p.line(-44, 31)
                p.line(-50, 17)
                p.closeSubpath()
                p.start(54, -13)
                p.line(65, -20)
                p.line(57, 6)
                p.line(51, 9)
                p.closeSubpath()
                p.start(57, 13)
                p.line(51, 27)
                p.line(44, 31)
                p.line(50, 17)
                p.closeSubpath()
            },
            Layer(.silk) { p in
                p.start(-11, 51)
                p.line(0, 55)
                p.line(11, 51)
                p.quad(10, 60, 0, 66)
                p.quad(-10, 60, -11, 51)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink) { p in
                p.start(2, 7)
                p.line(198, 7)
                p.line(189, 33)
                p.line(167, 40)
                p.line(105, 40)
                p.line(100, 44)
                p.line(95, 40)
                p.line(33, 40)
                p.line(11, 33)
                p.closeSubpath()
            },
            Layer(.silk) { p in
                p.start(6, 13)
                p.line(18, 16)
                p.line(30, 13)
                p.quad(30, 28, 18, 35)
                p.quad(6, 28, 6, 13)
                p.closeSubpath()
            },
            Layer(.ink) { p in
                p.start(21, 16)
                p.line(11, 25)
                p.line(17, 25)
                p.line(15, 32)
                p.line(24, 22)
                p.line(19, 22)
                p.closeSubpath()
            },
            Layer(.silk) { p in
                p.start(170, 36)
                p.line(185, 29)
                p.line(192, 13)
                p.line(182, 17)
                p.closeSubpath()
            }
        ])
}

// MARK: - Additional community ornaments

private extension FrameArt {
    // Lưu Ly · rainbow_spin
    static let glass = FrameArt("15183D", "425499", "7CF3FA", "FFF7E5",
        ring: [
            Layer(.opal, width: 6, alpha: 0.33) { p in
                p.disc(0, 0, 53, 53)
            },
            Layer(.lunar, .refraction, alpha: 0.72, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(0, -53, 17, 15)
            },
            Layer(.solar, .refraction, alpha: 0.63, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(0, 52, 17, 14)
            },
            Layer(.shell, width: 1.4, alpha: 0.84) { p in
                p.disc(0, 0, 50.8, 50.8)
            },
            Layer(.opal, .refraction, width: 3.6, alpha: 0.95, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(0, 0, 54, 54)
            },
            Layer(.opal, .refraction, alpha: 0.92, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(0, -66)
                p.line(7, -56)
                p.line(4, -49)
                p.line(-4, -49)
                p.line(-7, -56)
                p.closeSubpath()
                p.start(-9, -59)
                p.line(-21, -54)
                p.line(-11, -51)
                p.closeSubpath()
                p.start(9, -59)
                p.line(21, -54)
                p.line(11, -51)
                p.closeSubpath()
                p.start(66, 0)
                p.line(56, 7)
                p.line(49, 4)
                p.line(49, -4)
                p.line(56, -7)
                p.closeSubpath()
                p.start(59, -9)
                p.line(54, -21)
                p.line(51, -11)
                p.closeSubpath()
                p.start(59, 9)
                p.line(54, 21)
                p.line(51, 11)
                p.closeSubpath()
                p.start(0, 66)
                p.line(-7, 56)
                p.line(-4, 49)
                p.line(4, 49)
                p.line(7, 56)
                p.closeSubpath()
                p.start(9, 59)
                p.line(21, 54)
                p.line(11, 51)
                p.closeSubpath()
                p.start(-9, 59)
                p.line(-21, 54)
                p.line(-11, 51)
                p.closeSubpath()
                p.start(-66, 0)
                p.line(-56, -7)
                p.line(-49, -4)
                p.line(-49, 4)
                p.line(-56, 7)
                p.closeSubpath()
                p.start(-59, 9)
                p.line(-54, 21)
                p.line(-51, 11)
                p.closeSubpath()
                p.start(-59, -9)
                p.line(-54, -21)
                p.line(-51, -11)
                p.closeSubpath()
            },
            Layer(.white, .refraction, alpha: 0.6, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(0, -66)
                p.line(0, -50)
                p.line(-7, -56)
                p.closeSubpath()
                p.start(-8, -56)
                p.line(-21, -54)
                p.line(-13, -56)
                p.closeSubpath()
                p.start(0, -52)
                p.line(5, -55)
                p.line(2, -50)
                p.closeSubpath()
                p.start(66, 0)
                p.line(50, 0)
                p.line(56, -7)
                p.closeSubpath()
                p.start(56, -8)
                p.line(54, -21)
                p.line(56, -13)
                p.closeSubpath()
                p.start(52, 0)
                p.line(55, 5)
                p.line(50, 2)
                p.closeSubpath()
                p.start(0, 66)
                p.line(0, 50)
                p.line(7, 56)
                p.closeSubpath()
                p.start(8, 56)
                p.line(21, 54)
                p.line(13, 56)
                p.closeSubpath()
                p.start(0, 52)
                p.line(-5, 55)
                p.line(-2, 50)
                p.closeSubpath()
                p.start(-66, 0)
                p.line(-50, 0)
                p.line(-56, 7)
                p.closeSubpath()
                p.start(-56, 8)
                p.line(-54, 21)
                p.line(-56, 13)
                p.closeSubpath()
                p.start(-52, 0)
                p.line(-55, -5)
                p.line(-50, -2)
                p.closeSubpath()
            },
            Layer(.shell, .refraction, alpha: 0.94, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(-40, -45)
                p.line(-36.5, -40)
                p.line(-40, -35)
                p.line(-43.5, -40)
                p.closeSubpath()
                p.start(45, -40)
                p.line(40, -36.5)
                p.line(35, -40)
                p.line(40, -43.5)
                p.closeSubpath()
                p.start(40, 45)
                p.line(36.5, 40)
                p.line(40, 35)
                p.line(43.5, 40)
                p.closeSubpath()
                p.start(-45, 40)
                p.line(-40, 36.5)
                p.line(-35, 40)
                p.line(-40, 43.5)
                p.closeSubpath()
            },
            Layer(.white, .flickerA, width: 1, alpha: 0.82) { p in
                p.start(15, -49)
                p.quad(33, -44, 42, -30)
                p.start(49, 15)
                p.quad(44, 33, 30, 42)
                p.start(-15, 49)
                p.quad(-33, 44, -42, 30)
                p.start(-49, -15)
                p.quad(-44, -33, -30, -42)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(-28, -46, 10.2)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(-28, -46, 6)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(31, 43, 6.8)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(31, 43, 4)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(4, 24)
                p.line(22, 7)
                p.line(61, 7)
                p.line(100, 4)
                p.line(139, 7)
                p.line(178, 7)
                p.line(196, 24)
                p.line(178, 41)
                p.line(137, 41)
                p.line(100, 44)
                p.line(63, 41)
                p.line(22, 41)
                p.closeSubpath()
            },
            Layer(.opal, width: 1.7, alpha: 0.95) { p in
                p.start(4, 24)
                p.line(22, 7)
                p.line(61, 7)
                p.line(100, 4)
                p.line(139, 7)
                p.line(178, 7)
                p.line(196, 24)
                p.line(178, 41)
                p.line(137, 41)
                p.line(100, 44)
                p.line(63, 41)
                p.line(22, 41)
                p.closeSubpath()
            },
            Layer(.nimbus, .flickerA, alpha: 0.62) { p in
                p.disc(23, 23, 26, 19)
            },
            Layer(.solar, .flickerB, alpha: 0.65) { p in
                p.disc(177, 23, 26, 19)
            },
            Layer(.opal, alpha: 0.96) { p in
                p.start(3, 24)
                p.line(19, 6)
                p.line(27, 24)
                p.line(19, 42)
                p.closeSubpath()
                p.start(23, 7)
                p.line(40, 8)
                p.line(28, 19)
                p.closeSubpath()
                p.start(24, 41)
                p.line(43, 40)
                p.line(29, 31)
                p.closeSubpath()
                p.start(197, 24)
                p.line(181, 6)
                p.line(173, 24)
                p.line(181, 42)
                p.closeSubpath()
                p.start(177, 7)
                p.line(160, 8)
                p.line(172, 19)
                p.closeSubpath()
                p.start(176, 41)
                p.line(157, 40)
                p.line(171, 31)
                p.closeSubpath()
            },
            Layer(.white, .flickerA, alpha: 0.44) { p in
                p.start(4, 24)
                p.line(19, 6)
                p.line(16, 24)
                p.line(19, 42)
                p.closeSubpath()
                p.start(16, 24)
                p.line(27, 24)
                p.line(19, 42)
                p.closeSubpath()
                p.start(196, 24)
                p.line(181, 6)
                p.line(184, 24)
                p.line(181, 42)
                p.closeSubpath()
                p.start(184, 24)
                p.line(173, 24)
                p.line(181, 42)
                p.closeSubpath()
            },
            Layer(.light, width: 0.78, alpha: 0.74) { p in
                p.start(7, 24)
                p.line(19, 13)
                p.line(23, 24)
                p.line(19, 35)
                p.closeSubpath()
                p.start(32, 12)
                p.line(68, 9)
                p.start(193, 24)
                p.line(181, 13)
                p.line(177, 24)
                p.line(181, 35)
                p.closeSubpath()
                p.start(168, 12)
                p.line(132, 9)
            },
            Layer(.rim, .shimmer, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(10, 22)
                p.line(24, 7)
                p.line(62, 7)
                p.line(100, 4)
                p.line(146, 7)
                p.line(177, 7)
                p.line(194, 24)
            },
            Layer(.light, .shimmer, width: 1.1, alpha: 0.98) { p in
                p.start(10, 22)
                p.line(24, 7)
                p.line(62, 7)
                p.line(100, 4)
                p.line(146, 7)
                p.line(177, 7)
                p.line(194, 24)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(18, 24, 8.5)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(18, 24, 5)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(180, 24, 8.5)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(180, 24, 5)
            }
        ])

    // Linh Mạch · neon_pulse
    static let meridian = FrameArt("092237", "125F74", "35EDCF", "DBFFF8",
        ring: [
            Layer(.enamel, width: 5, alpha: 0.6) { p in
                p.disc(0, 0, 52, 52)
            },
            Layer(.nimbus, .flickerA, alpha: 0.68) { p in
                p.disc(-55, 0, 13, 21)
            },
            Layer(.nimbus, .flickerA, alpha: 0.68) { p in
                p.disc(55, 0, 13, 21)
            },
            Layer(.nimbus, .flickerB, alpha: 0.79) { p in
                p.disc(0, 53, 20, 14)
            },
            Layer(.rim, width: 1.1, alpha: 0.84) { p in
                p.disc(0, 0, 51, 51)
            },
            Layer(.aura, width: 2.5, alpha: 0.56) { p in
                p.start(-3, -53)
                p.cubic(-41, -54, -61, -19, -54, 9)
                p.line(-58, 16)
                p.cubic(-54, 37, -33, 52, -10, 54)
                p.start(3, -53)
                p.cubic(41, -54, 61, -19, 54, 9)
                p.line(58, 16)
                p.cubic(54, 37, 33, 52, 10, 54)
            },
            Layer(.rim, width: 1.1, alpha: 0.85) { p in
                p.start(-19, -55)
                p.quad(-48, -46, -54, -18)
                p.line(-61, -11)
                p.line(-61, 10)
                p.start(-43, 39)
                p.quad(-33, 51, -20, 55)
                p.start(19, -55)
                p.quad(48, -46, 54, -18)
                p.line(61, -11)
                p.line(61, 10)
                p.start(43, 39)
                p.quad(33, 51, 20, 55)
            },
            Layer(.rim, .currents, width: 4.949999999999999, alpha: 0.21) { p in
                p.start(-3, -53)
                p.cubic(-41, -54, -61, -19, -54, 9)
                p.line(-58, 16)
                p.cubic(-54, 37, -33, 52, -10, 54)
            },
            Layer(.light, .currents, width: 1.65, alpha: 0.98) { p in
                p.start(-3, -53)
                p.cubic(-41, -54, -61, -19, -54, 9)
                p.line(-58, 16)
                p.cubic(-54, 37, -33, 52, -10, 54)
            },
            Layer(.rim, .currents, width: 4.949999999999999, alpha: 0.21) { p in
                p.start(3, -53)
                p.cubic(41, -54, 61, -19, 54, 9)
                p.line(58, 16)
                p.cubic(54, 37, 33, 52, 10, 54)
            },
            Layer(.light, .currents, width: 1.65, alpha: 0.98) { p in
                p.start(3, -53)
                p.cubic(41, -54, 61, -19, 54, 9)
                p.line(58, 16)
                p.cubic(54, 37, 33, 52, 10, 54)
            },
            Layer(.aura, .flickerB, alpha: 0.95) { p in
                p.start(-61, -16)
                p.quad(-54, -4, -56, 9)
                p.line(-61, 18)
                p.line(-65, 2)
                p.closeSubpath()
                p.start(61, -16)
                p.quad(54, -4, 56, 9)
                p.line(61, 18)
                p.line(65, 2)
                p.closeSubpath()
            },
            Layer(.enamel, alpha: 0.92) { p in
                p.start(-20, 49)
                p.quad(0, 52, 20, 49)
                p.quad(12, 54, 0, 66)
                p.quad(-12, 54, -20, 49)
                p.closeSubpath()
            },
            Layer(.rim, .breatheJade, alpha: 0.27, pivot: CGPoint(x: 0, y: 55)) { p in
                p.disc(0, 55, 7, 7)
            },
            Layer(.aura, .flickerA, alpha: 0.98) { p in
                p.start(0, 46)
                p.line(6, 55)
                p.line(0, 64)
                p.line(-6, 55)
                p.closeSubpath()
            },
            Layer(.light, .flickerA, alpha: 0.96) { p in
                p.start(0, 50.23)
                p.line(2.4, 55)
                p.line(0, 59.77)
                p.line(-2.4, 55)
                p.closeSubpath()
            },
            Layer(.light, .lightOne, alpha: 0.9) { p in
                p.disc(-15, -55, 1.8, 1.8)
                p.disc(-61, 14, 1.7, 1.7)
                p.start(13.2, -55)
                p.cubic(13.2, -54.01, 14.01, -53.2, 15, -53.2)
                p.cubic(15.99, -53.2, 16.8, -54.01, 16.8, -55)
                p.cubic(16.8, -55.99, 15.99, -56.8, 15, -56.8)
                p.cubic(14.01, -56.8, 13.2, -55.99, 13.2, -55)
                p.closeSubpath()
                p.start(59.3, 14)
                p.cubic(59.3, 14.94, 60.06, 15.7, 61, 15.7)
                p.cubic(61.94, 15.7, 62.7, 14.94, 62.7, 14)
                p.cubic(62.7, 13.06, 61.94, 12.3, 61, 12.3)
                p.cubic(60.06, 12.3, 59.3, 13.06, 59.3, 14)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(4, 26)
                p.quad(19, 21, 24, 10)
                p.quad(57, 5, 100, 7)
                p.quad(143, 5, 176, 10)
                p.quad(181, 21, 196, 26)
                p.line(179, 30)
                p.line(170, 40)
                p.quad(101, 37, 100, 44)
                p.quad(99, 37, 30, 40)
                p.line(21, 30)
                p.closeSubpath()
            },
            Layer(.aura, width: 1.15, alpha: 0.95) { p in
                p.start(4, 26)
                p.quad(19, 21, 24, 10)
                p.quad(57, 5, 100, 7)
                p.quad(143, 5, 176, 10)
                p.quad(181, 21, 196, 26)
                p.line(179, 30)
                p.line(170, 40)
                p.quad(101, 37, 100, 44)
                p.quad(99, 37, 30, 40)
                p.line(21, 30)
                p.closeSubpath()
            },
            Layer(.nimbus, .flickerA, alpha: 0.8) { p in
                p.disc(20, 26, 23, 18)
            },
            Layer(.nimbus, .flickerA, alpha: 0.8) { p in
                p.disc(180, 26, 23, 18)
            },
            Layer(.rim, width: 1, alpha: 0.65) { p in
                p.start(8, 25)
                p.quad(19, 25, 28, 13)
                p.quad(63, 8, 100, 10)
                p.quad(137, 8, 172, 13)
                p.quad(181, 25, 192, 25)
            },
            Layer(.rim, .currents, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(8, 25)
                p.quad(19, 25, 28, 13)
                p.quad(63, 8, 100, 10)
                p.quad(137, 8, 172, 13)
                p.quad(181, 25, 192, 25)
            },
            Layer(.light, .currents, width: 1.1, alpha: 0.98) { p in
                p.start(8, 25)
                p.quad(19, 25, 28, 13)
                p.quad(63, 8, 100, 10)
                p.quad(137, 8, 172, 13)
                p.quad(181, 25, 192, 25)
            },
            Layer(.aura, .flickerA, alpha: 0.79) { p in
                p.start(4, 25)
                p.quad(17, 25, 28, 12)
                p.line(20, 24)
                p.line(33, 36)
                p.line(16, 29)
                p.closeSubpath()
                p.start(196, 25)
                p.quad(183, 25, 172, 12)
                p.line(180, 24)
                p.line(167, 36)
                p.line(184, 29)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.1, alpha: 0.9) { p in
                p.start(4, 31)
                p.line(15, 34)
                p.line(24, 42)
                p.line(55, 42)
                p.start(7, 19)
                p.line(15, 16)
                p.line(21, 9)
                p.start(196, 31)
                p.line(185, 34)
                p.line(176, 42)
                p.line(145, 42)
                p.start(193, 19)
                p.line(185, 16)
                p.line(179, 9)
            },
            Layer(.aura, .flickerA, alpha: 0.98) { p in
                p.start(100, 32)
                p.line(106, 39)
                p.line(100, 46)
                p.line(94, 39)
                p.closeSubpath()
            },
            Layer(.light, .flickerA, alpha: 0.96) { p in
                p.start(100, 35.29)
                p.line(102.4, 39)
                p.line(100, 42.71)
                p.line(97.6, 39)
                p.closeSubpath()
            },
            Layer(.light, .flickerB) { p in
                p.disc(18, 25, 2.6, 2.6)
                p.start(179.4, 25)
                p.cubic(179.4, 26.44, 180.56, 27.6, 182, 27.6)
                p.cubic(183.44, 27.6, 184.6, 26.44, 184.6, 25)
                p.cubic(184.6, 23.56, 183.44, 22.4, 182, 22.4)
                p.cubic(180.56, 22.4, 179.4, 23.56, 179.4, 25)
                p.closeSubpath()
            }
        ])

    // Lưu Tinh · comet
    static let meteor = FrameArt("191635", "5D317F", "FFAA65", "FFF6D5",
        ring: [
            Layer(.silk, width: 1.4, alpha: 0.84) { p in
                p.disc(0, 0, 51.2, 51.2)
            },
            Layer(.enamel, width: 3, alpha: 0.37) { p in
                p.disc(0, 0, 54, 54)
            },
            Layer(.aura, .cometTail, alpha: 0.98, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(-53, 20)
                p.cubic(-72, -32, -15, -82, 32, -49)
                p.quad(41, -43, 45, -37)
                p.quad(6, -64, -28, -42)
                p.cubic(-52, -27, -57, 1, -53, 20)
                p.closeSubpath()
            },
            Layer(.rim, .cometTail, alpha: 0.7, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(-60, 3)
                p.cubic(-65, -47, -13, -74, 32, -52)
                p.cubic(3, -71, -63, -55, -60, 3)
                p.closeSubpath()
                p.start(-39, -37)
                p.quad(-12, -65, 35, -43)
                p.quad(-9, -60, -39, -37)
                p.closeSubpath()
            },
            Layer(.solar, .cometTail, alpha: 0.93, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(43, -37, 15, 15)
            },
            Layer(.rim, .cometTail, alpha: 0.32, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(43, -37, 8.4, 8.4)
            },
            Layer(.light, .cometTail, pivot: CGPoint(x: 0, y: 0)) { p in
                p.twinkle(43, -37, 11)
                p.disc(43, -37, 4.3, 4.3)
            },
            Layer(.light, .cometTail, alpha: 0.87, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(-46, -32, 1.2, 1.2)
                p.disc(-24, -57, 1.6, 1.6)
                p.twinkle(10, -60, 4)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(-31, 43, 8.5)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(-31, 43, 5)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(25, 49, 5.1)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(25, 49, 3)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(2, 32)
                p.quad(30, 27, 52, 8)
                p.quad(97, 11, 136, 8)
                p.cubic(175, 2, 195, 12, 191, 26)
                p.cubic(188, 41, 160, 42, 143, 41)
                p.quad(66, 38, 13, 43)
                p.line(34, 32)
                p.closeSubpath()
            },
            Layer(.aura, width: 1.15, alpha: 0.95) { p in
                p.start(2, 32)
                p.quad(30, 27, 52, 8)
                p.quad(97, 11, 136, 8)
                p.cubic(175, 2, 195, 12, 191, 26)
                p.cubic(188, 41, 160, 42, 143, 41)
                p.quad(66, 38, 13, 43)
                p.line(34, 32)
                p.closeSubpath()
            },
            Layer(.aura, .flickerA, alpha: 0.85) { p in
                p.start(1, 35)
                p.quad(33, 20, 50, 6)
                p.quad(43, 21, 19, 31)
                p.line(32, 28)
                p.quad(22, 35, 1, 35)
                p.closeSubpath()
                p.start(7, 43)
                p.quad(17, 41, 33, 34)
                p.line(25, 40)
                p.closeSubpath()
            },
            Layer(.rim, alpha: 0.85) { p in
                p.start(91, 8)
                p.quad(152, 8, 180, 16)
                p.quad(184, 17, 184, 22)
                p.quad(172, 14, 91, 8)
                p.closeSubpath()
            },
            Layer(.rim, .streak, width: 4.199999999999999, alpha: 0.21) { p in
                p.start(12, 36)
                p.quad(47, 7, 65, 9)
                p.quad(152, 3, 182, 19)
            },
            Layer(.light, .streak, width: 1.4, alpha: 0.98) { p in
                p.start(12, 36)
                p.quad(47, 7, 65, 9)
                p.quad(152, 3, 182, 19)
            },
            Layer(.solar, .flickerA, alpha: 0.9) { p in
                p.disc(181, 22, 20, 19)
            },
            Layer(.rim, .flickerA, alpha: 0.28) { p in
                p.twinkle(182, 22, 18.7)
            },
            Layer(.light, .flickerA, alpha: 0.99) { p in
                p.twinkle(182, 22, 11)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(28, 30, 6.8)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(28, 30, 4)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(158, 36, 5.1)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(158, 36, 3)
            }
        ])

    // Nhật Nguyệt · twin_orbit
    static let eclipse = FrameArt("101E42", "194B79", "FFB755", "FFF2BE",
        ring: [
            Layer(.moonbeam, width: 1.3, alpha: 0.86) { p in
                p.disc(0, 0, 51, 51)
            },
            Layer(.sunbeam, .noon, width: 2, alpha: 0.95, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(-53, 18)
                p.cubic(-69, -10, -40, -60, -2, -56)
                p.cubic(17, -56, 26, -51, 39, -39)
            },
            Layer(.moonbeam, .noon, width: 2, alpha: 0.95, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(53, -18)
                p.cubic(69, 10, 40, 60, 2, 56)
                p.cubic(-17, 56, -26, 51, -39, 39)
            },
            Layer(.noir, .noon, alpha: 0.92, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(-42, -35, 12, 12)
            },
            Layer(.noir, .noon, alpha: 0.96, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(42, 35, 11, 11)
            },
            Layer(.solar, .noon, alpha: 0.88, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(-42, -35, 18, 18)
            },
            Layer(.lunar, .noon, alpha: 0.73, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(42, 35, 17, 17)
            },
            Layer(.sunbeam, .noon, alpha: 0.92, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(-42, -48.65)
                p.line(-40.63, -43.4)
                p.line(-43.37, -43.4)
                p.closeSubpath()
                p.start(-35.17, -46.82)
                p.line(-36.61, -41.59)
                p.line(-38.99, -42.96)
                p.closeSubpath()
                p.start(-30.18, -41.83)
                p.line(-34.04, -38.01)
                p.line(-35.41, -40.39)
                p.closeSubpath()
                p.start(-28.35, -35)
                p.line(-33.6, -33.63)
                p.line(-33.6, -36.37)
                p.closeSubpath()
                p.start(-30.18, -28.18)
                p.line(-35.41, -29.61)
                p.line(-34.04, -31.99)
                p.closeSubpath()
                p.start(-35.17, -23.18)
                p.line(-38.99, -27.04)
                p.line(-36.61, -28.41)
                p.closeSubpath()
                p.start(-42, -21.35)
                p.line(-43.37, -26.6)
                p.line(-40.63, -26.6)
                p.closeSubpath()
                p.start(-48.83, -23.18)
                p.line(-47.39, -28.41)
                p.line(-45.01, -27.04)
                p.closeSubpath()
                p.start(-53.82, -28.18)
                p.line(-49.96, -31.99)
                p.line(-48.59, -29.61)
                p.closeSubpath()
                p.start(-55.65, -35)
                p.line(-50.4, -36.37)
                p.line(-50.4, -33.63)
                p.closeSubpath()
                p.start(-53.82, -41.83)
                p.line(-48.59, -40.39)
                p.line(-49.96, -38.01)
                p.closeSubpath()
                p.start(-48.83, -46.82)
                p.line(-45.01, -42.96)
                p.line(-47.39, -41.59)
                p.closeSubpath()
            },
            Layer(.sunbeam, .noon, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(-42, -35, 7.98, 7.98)
            },
            Layer(.light, .noon, alpha: 0.99, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(-42, -35, 5.88, 5.88)
            },
            Layer(.moonbeam, .noon, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(43.83, 24.39)
                p.cubic(30.7, 25.13, 28.78, 44.97, 43.1, 44.99)
                p.quad(51.34, 45.28, 53.38, 35.65)
                p.quad(46.04, 44.37, 39.69, 38.56)
                p.quad(33.14, 31.77, 43.83, 24.39)
                p.closeSubpath()
            },
            Layer(.white, .noon, pivot: CGPoint(x: 0, y: 0)) { p in
                p.twinkle(46, 33, 3.9)
            },
            Layer(.light, .lightTwo, alpha: 0.86) { p in
                p.twinkle(-21, 52, 3.7)
                p.start(21, 48.3)
                p.quad(20.63, 51.56, 18.19, 52)
                p.quad(20.63, 52.44, 21, 55.7)
                p.quad(21.37, 52.44, 23.81, 52)
                p.quad(21.37, 51.56, 21, 48.3)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(4, 24)
                p.quad(5, 6, 25, 7)
                p.quad(80, 14, 100, 6)
                p.quad(120, 14, 175, 7)
                p.quad(195, 6, 196, 24)
                p.quad(195, 42, 175, 41)
                p.quad(120, 35, 100, 42)
                p.quad(80, 35, 25, 41)
                p.quad(5, 42, 4, 24)
                p.closeSubpath()
            },
            Layer(.moonbeam, width: 1.15, alpha: 0.95) { p in
                p.start(4, 24)
                p.quad(5, 6, 25, 7)
                p.quad(80, 14, 100, 6)
                p.quad(120, 14, 175, 7)
                p.quad(195, 6, 196, 24)
                p.quad(195, 42, 175, 41)
                p.quad(120, 35, 100, 42)
                p.quad(80, 35, 25, 41)
                p.quad(5, 42, 4, 24)
                p.closeSubpath()
            },
            Layer(.sunbeam, width: 1.3, alpha: 0.94) { p in
                p.start(12, 39)
                p.quad(52, 32, 97, 39)
                p.quad(118, 42, 155, 40)
            },
            Layer(.sunbeam, alpha: 0.8) { p in
                p.start(21, 8)
                p.quad(53, 5, 75, 9)
                p.quad(44, 9, 29, 14)
                p.closeSubpath()
            },
            Layer(.solar, .flickerA, alpha: 0.94) { p in
                p.disc(21, 24, 21, 21)
            },
            Layer(.lunar, .flickerB, alpha: 0.88) { p in
                p.disc(178, 24, 21, 21)
            },
            Layer(.sunbeam, .sun, alpha: 0.92, pivot: CGPoint(x: 21, y: 24)) { p in
                p.start(21, 9.05)
                p.line(22.5, 14.8)
                p.line(19.5, 14.8)
                p.closeSubpath()
                p.start(28.48, 11.05)
                p.line(26.9, 16.78)
                p.line(24.3, 15.28)
                p.closeSubpath()
                p.start(33.95, 16.52)
                p.line(29.72, 20.7)
                p.line(28.22, 18.1)
                p.closeSubpath()
                p.start(35.95, 24)
                p.line(30.2, 25.5)
                p.line(30.2, 22.5)
                p.closeSubpath()
                p.start(33.95, 31.48)
                p.line(28.22, 29.9)
                p.line(29.72, 27.3)
                p.closeSubpath()
                p.start(28.48, 36.95)
                p.line(24.3, 32.72)
                p.line(26.9, 31.22)
                p.closeSubpath()
                p.start(21, 38.95)
                p.line(19.5, 33.2)
                p.line(22.5, 33.2)
                p.closeSubpath()
                p.start(13.53, 36.95)
                p.line(15.1, 31.22)
                p.line(17.7, 32.72)
                p.closeSubpath()
                p.start(8.05, 31.48)
                p.line(12.28, 27.3)
                p.line(13.78, 29.9)
                p.closeSubpath()
                p.start(6.05, 24)
                p.line(11.8, 22.5)
                p.line(11.8, 25.5)
                p.closeSubpath()
                p.start(8.05, 16.52)
                p.line(13.78, 18.1)
                p.line(12.28, 20.7)
                p.closeSubpath()
                p.start(13.53, 11.05)
                p.line(17.7, 15.28)
                p.line(15.1, 16.78)
                p.closeSubpath()
            },
            Layer(.sunbeam, .sun, pivot: CGPoint(x: 21, y: 24)) { p in
                p.disc(21, 24, 8.74, 8.74)
            },
            Layer(.light, .sun, alpha: 0.99, pivot: CGPoint(x: 21, y: 24)) { p in
                p.disc(21, 24, 6.44, 6.44)
            },
            Layer(.moonbeam, .moon, pivot: CGPoint(x: 178, y: 24)) { p in
                p.start(180.16, 11.48)
                p.cubic(164.67, 12.36, 162.4, 35.76, 179.3, 35.79)
                p.quad(189.02, 36.13, 191.43, 24.76)
                p.quad(182.76, 35.05, 175.27, 28.2)
                p.quad(167.54, 20.19, 180.16, 11.48)
                p.closeSubpath()
            },
            Layer(.white, .moon, pivot: CGPoint(x: 178, y: 24)) { p in
                p.twinkle(182.72, 21.64, 4.6)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(100, 7, 8.5)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(100, 7, 5)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(100, 41, 6.46)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(100, 41, 3.8)
            },
            Layer(.rim, .trailOfStars, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(21, 7)
                p.quad(75, 14, 100, 6)
                p.quad(127, 14, 178, 7)
            },
            Layer(.moonbeam, .trailOfStars, width: 1.1, alpha: 0.98) { p in
                p.start(21, 7)
                p.quad(75, 14, 100, 6)
                p.quad(127, 14, 178, 7)
            }
        ])

    // Thiên Phù · rune_circle
    static let talisman = FrameArt("321419", "912F1A", "FCC05D", "FFF1B2",
        ring: [
            Layer(.rim, width: 1.7, alpha: 0.96) { p in
                p.disc(0, 0, 50.7, 50.7)
            },
            Layer(.enamel, width: 8, alpha: 0.57) { p in
                p.disc(0, 0, 56, 56)
            },
            Layer(.rim, .mantra, width: 1.45, alpha: 0.95, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(-5, -53)
                p.line(-5, -58)
                p.line(-1, -58)
                p.line(-1, -55)
                p.line(3, -55)
                p.line(3, -60)
                p.start(6, -56)
                p.line(6, -53)
                p.start(11.62, -51.95)
                p.line(13.17, -56.71)
                p.line(16.97, -55.47)
                p.line(16.04, -52.62)
                p.line(19.85, -51.38)
                p.line(21.39, -56.14)
                p.start(23.01, -51.41)
                p.line(22.08, -48.55)
                p.start(27.11, -45.82)
                p.line(30.05, -49.86)
                p.line(33.28, -47.51)
                p.line(31.52, -45.08)
                p.line(34.76, -42.73)
                p.line(37.69, -46.78)
                p.start(37.77, -41.78)
                p.line(36.01, -39.35)
                p.start(39.94, -35.2)
                p.line(43.98, -38.14)
                p.line(46.34, -34.9)
                p.line(43.91, -33.14)
                p.line(46.26, -29.9)
                p.line(50.3, -32.84)
                p.start(48.83, -28.06)
                p.line(46.4, -26.3)
                p.start(48.86, -21.13)
                p.line(53.62, -22.68)
                p.line(54.85, -18.87)
                p.line(52, -17.95)
                p.line(53.24, -14.14)
                p.line(57.99, -15.69)
                p.start(55.11, -11.6)
                p.line(52.26, -10.67)
                p.start(53, -5)
                p.line(58, -5)
                p.line(58, -1)
                p.line(55, -1)
                p.line(55, 3)
                p.line(60, 3)
                p.start(56, 6)
                p.line(53, 6)
                p.start(51.95, 11.62)
                p.line(56.71, 13.17)
                p.line(55.47, 16.97)
                p.line(52.62, 16.04)
                p.line(51.38, 19.85)
                p.line(56.14, 21.39)
                p.start(51.41, 23.01)
                p.line(48.55, 22.08)
                p.start(45.82, 27.11)
                p.line(49.86, 30.05)
                p.line(47.51, 33.28)
                p.line(45.08, 31.52)
                p.line(42.73, 34.76)
                p.line(46.78, 37.69)
                p.start(41.78, 37.77)
                p.line(39.35, 36.01)
                p.start(35.2, 39.94)
                p.line(38.14, 43.98)
                p.line(34.9, 46.34)
                p.line(33.14, 43.91)
                p.line(29.9, 46.26)
                p.line(32.84, 50.3)
                p.start(28.06, 48.83)
                p.line(26.3, 46.4)
                p.start(21.13, 48.86)
                p.line(22.68, 53.62)
                p.line(18.87, 54.85)
                p.line(17.95, 52)
                p.line(14.14, 53.24)
                p.line(15.69, 57.99)
                p.start(11.6, 55.11)
                p.line(10.67, 52.26)
                p.start(5, 53)
                p.line(5, 58)
                p.line(1, 58)
                p.line(1, 55)
                p.line(-3, 55)
                p.line(-3, 60)
                p.start(-6, 56)
                p.line(-6, 53)
                p.start(-11.62, 51.95)
                p.line(-13.17, 56.71)
                p.line(-16.97, 55.47)
                p.line(-16.04, 52.62)
                p.line(-19.85, 51.38)
                p.line(-21.39, 56.14)
                p.start(-23.01, 51.41)
                p.line(-22.08, 48.55)
                p.start(-27.11, 45.82)
                p.line(-30.05, 49.86)
                p.line(-33.28, 47.51)
                p.line(-31.52, 45.08)
                p.line(-34.76, 42.73)
                p.line(-37.69, 46.78)
                p.start(-37.77, 41.78)
                p.line(-36.01, 39.35)
                p.start(-39.94, 35.2)
                p.line(-43.98, 38.14)
                p.line(-46.34, 34.9)
                p.line(-43.91, 33.14)
                p.line(-46.26, 29.9)
                p.line(-50.3, 32.84)
                p.start(-48.83, 28.06)
                p.line(-46.4, 26.3)
                p.start(-48.86, 21.13)
                p.line(-53.62, 22.68)
                p.line(-54.85, 18.87)
                p.line(-52, 17.95)
                p.line(-53.24, 14.14)
                p.line(-57.99, 15.69)
                p.start(-55.11, 11.6)
                p.line(-52.26, 10.67)
                p.start(-53, 5)
                p.line(-58, 5)
                p.line(-58, 1)
                p.line(-55, 1)
                p.line(-55, -3)
                p.line(-60, -3)
                p.start(-56, -6)
                p.line(-53, -6)
                p.start(-51.95, -11.62)
                p.line(-56.71, -13.17)
                p.line(-55.47, -16.97)
                p.line(-52.62, -16.04)
                p.line(-51.38, -19.85)
                p.line(-56.14, -21.39)
                p.start(-51.41, -23.01)
                p.line(-48.55, -22.08)
                p.start(-45.82, -27.11)
                p.line(-49.86, -30.05)
                p.line(-47.51, -33.28)
                p.line(-45.08, -31.52)
                p.line(-42.73, -34.76)
                p.line(-46.78, -37.69)
                p.start(-41.78, -37.77)
                p.line(-39.35, -36.01)
                p.start(-35.2, -39.94)
                p.line(-38.14, -43.98)
                p.line(-34.9, -46.34)
                p.line(-33.14, -43.91)
                p.line(-29.9, -46.26)
                p.line(-32.84, -50.3)
                p.start(-28.06, -48.83)
                p.line(-26.3, -46.4)
                p.start(-21.13, -48.86)
                p.line(-22.68, -53.62)
                p.line(-18.87, -54.85)
                p.line(-17.95, -52)
                p.line(-14.14, -53.24)
                p.line(-15.69, -57.99)
                p.start(-11.6, -55.11)
                p.line(-10.67, -52.26)
            },
            Layer(.rim, width: 1, alpha: 0.68) { p in
                p.disc(0, 0, 61, 61)
            },
            Layer(.rim, width: 1.4, alpha: 0.84) { p in
                p.start(-6, -63)
                p.line(0, -66)
                p.line(6, -63)
                p.start(63, -6)
                p.line(66, 0)
                p.line(63, 6)
                p.start(6, 63)
                p.line(0, 66)
                p.line(-6, 63)
                p.start(-63, 6)
                p.line(-66, 0)
                p.line(-63, -6)
            },
            Layer(.nimbus, .flickerA, alpha: 0.87) { p in
                p.disc(39, 36, 20, 20)
            },
            Layer(.rim, .glyph) { p in
                p.start(26.77, 24.64)
                p.line(42.84, 18.79)
                p.line(53.23, 47.36)
                p.line(43.9, 46.71)
                p.line(37.16, 53.21)
                p.closeSubpath()
            },
            Layer(.enamel, .glyph, width: 1.5675, alpha: 0.98) { p in
                p.start(37.65, 48.99)
                p.line(29.2, 25.78)
                p.line(41.7, 21.23)
                p.line(50.15, 44.44)
                p.start(31.72, 29.92)
                p.line(41.54, 26.34)
                p.start(36.1, 25.29)
                p.line(39.03, 33.32)
                p.line(36.19, 39.41)
                p.line(43.9, 35.59)
                p.line(39.35, 45.33)
                p.start(34.8, 32.84)
                p.line(41.95, 30.24)
                p.line(45.85, 40.95)
            },
            Layer(.light, .glyph, width: 1.4, alpha: 0.96) { p in
                p.start(30.34, 23.34)
                p.line(40.16, 19.77)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(-29, -50, 10.2)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(-29, -50, 6)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(7, 10)
                p.line(21, 10)
                p.line(21, 5)
                p.line(57, 8)
                p.line(143, 8)
                p.line(179, 5)
                p.line(179, 10)
                p.line(193, 10)
                p.line(189, 39)
                p.line(156, 39)
                p.line(150, 42)
                p.line(50, 42)
                p.line(44, 39)
                p.line(11, 39)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.15, alpha: 0.95) { p in
                p.start(7, 10)
                p.line(21, 10)
                p.line(21, 5)
                p.line(57, 8)
                p.line(143, 8)
                p.line(179, 5)
                p.line(179, 10)
                p.line(193, 10)
                p.line(189, 39)
                p.line(156, 39)
                p.line(150, 42)
                p.line(50, 42)
                p.line(44, 39)
                p.line(11, 39)
                p.closeSubpath()
            },
            Layer(.rim, width: 1, alpha: 0.76) { p in
                p.start(25, 13)
                p.line(32, 13)
                p.line(32, 10)
                p.line(61, 10)
                p.start(29, 30)
                p.line(29, 35)
                p.line(50, 35)
                p.line(50, 38)
                p.line(82, 38)
                p.start(175, 13)
                p.line(168, 13)
                p.line(168, 10)
                p.line(139, 10)
                p.start(171, 30)
                p.line(171, 35)
                p.line(150, 35)
                p.line(150, 38)
                p.line(118, 38)
            },
            Layer(.nimbus, .flickerA, alpha: 0.73) { p in
                p.disc(22, 23, 25, 21)
            },
            Layer(.nimbus, .flickerA, alpha: 0.73) { p in
                p.disc(178, 23, 25, 21)
            },
            Layer(.rim, .glyph) { p in
                p.start(6.01, 8.38)
                p.line(24.27, 5.16)
                p.line(29.99, 37.62)
                p.line(20.15, 35.17)
                p.line(11.73, 40.84)
                p.closeSubpath()
            },
            Layer(.enamel, .glyph, width: 1.6995, alpha: 0.98) { p in
                p.start(13.05, 36.42)
                p.line(8.4, 10.05)
                p.line(22.6, 7.55)
                p.line(27.25, 33.92)
                p.start(10.3, 14.94)
                p.line(21.46, 12.98)
                p.start(15.85, 10.83)
                p.line(17.46, 19.96)
                p.line(13.29, 25.92)
                p.line(22.24, 23.3)
                p.line(15.55, 32.84)
                p.start(13.05, 18.64)
                p.line(21.16, 17.21)
                p.line(23.31, 29.39)
            },
            Layer(.light, .glyph, width: 1.4, alpha: 0.96) { p in
                p.start(10.07, 7.66)
                p.line(21.22, 5.7)
            },
            Layer(.rim, .glyph) { p in
                p.start(175.73, 5.16)
                p.line(193.99, 8.38)
                p.line(188.27, 40.84)
                p.line(179.85, 35.17)
                p.line(170.01, 37.62)
                p.closeSubpath()
            },
            Layer(.enamel, .glyph, width: 1.6995, alpha: 0.98) { p in
                p.start(172.75, 33.92)
                p.line(177.4, 7.55)
                p.line(191.6, 10.05)
                p.line(186.95, 36.42)
                p.start(177.52, 12.8)
                p.line(188.68, 14.77)
                p.start(184.15, 10.83)
                p.line(182.54, 19.96)
                p.line(176.57, 24.13)
                p.line(185.88, 24.73)
                p.line(176.33, 31.41)
                p.start(178.84, 17.21)
                p.line(186.95, 18.64)
                p.line(184.81, 30.82)
            },
            Layer(.light, .glyph, width: 1.4, alpha: 0.96) { p in
                p.start(179.79, 5.88)
                p.line(190.95, 7.84)
            },
            Layer(.rim, .shimmer, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(25, 38)
                p.line(53, 38)
                p.line(61, 41)
                p.line(144, 41)
                p.line(153, 38)
                p.line(174, 38)
            },
            Layer(.light, .shimmer, width: 1.1, alpha: 0.98) { p in
                p.start(25, 38)
                p.line(53, 38)
                p.line(61, 41)
                p.line(144, 41)
                p.line(153, 38)
                p.line(174, 38)
            },
            Layer(.rim, .flickerB, alpha: 0.98) { p in
                p.start(100, 2)
                p.line(106, 7)
                p.line(100, 12)
                p.line(94, 7)
                p.closeSubpath()
            },
            Layer(.light, .flickerB, alpha: 0.96) { p in
                p.start(100, 4.35)
                p.line(102.4, 7)
                p.line(100, 9.65)
                p.line(97.6, 7)
                p.closeSubpath()
            }
        ])

    // Càn Khôn · double_ring
    static let heavens = FrameArt("141B2E", "314365", "D5B378", "FFF3CC",
        ring: [
            Layer(.rim, width: 1.8, alpha: 0.84) { p in
                p.disc(0, 0, 53, 53)
            },
            Layer(.nimbus, .flickerA, alpha: 0.67) { p in
                p.disc(0, -53, 23, 13)
            },
            Layer(.nimbus, .flickerB, alpha: 0.8) { p in
                p.disc(0, 53, 23, 13)
            },
            Layer(.moonbeam, width: 0.75, alpha: 0.73) { p in
                p.disc(0, 0, 50.5, 50.5)
            },
            Layer(.silk, .sail, width: 2.4, alpha: 0.99, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(-62, -6)
                p.cubic(-66, -33, -12, -61, 35, -54)
                p.cubic(73, -48, 67, -5, 53, 12)
                p.start(62, 6)
                p.cubic(66, 33, 12, 61, -35, 54)
                p.cubic(-73, 48, -67, 5, -53, -12)
            },
            Layer(.moonbeam, .pendulum, width: 1.3, alpha: 0.84, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(62, -6)
                p.cubic(66, -33, 12, -61, -35, -54)
                p.cubic(-73, -48, -67, -5, -53, 12)
                p.start(-62, 6)
                p.cubic(-66, 33, -12, 61, 35, 54)
                p.cubic(73, 48, 67, 5, 53, -12)
            },
            Layer(.aura) { p in
                p.start(0, -66)
                p.line(4.6, -56)
                p.line(0, -46)
                p.line(-4.6, -56)
                p.closeSubpath()
                p.start(66, 0)
                p.line(56, 4.6)
                p.line(46, 0)
                p.line(56, -4.6)
                p.closeSubpath()
                p.start(0, 66)
                p.line(-4.6, 56)
                p.line(0, 46)
                p.line(4.6, 56)
                p.closeSubpath()
                p.start(-66, 0)
                p.line(-56, -4.6)
                p.line(-46, 0)
                p.line(-56, 4.6)
                p.closeSubpath()
            },
            Layer(.light, .flickerA, alpha: 0.92) { p in
                p.start(0, -61)
                p.line(2, -56)
                p.line(0, -51)
                p.line(-2, -56)
                p.closeSubpath()
                p.start(61, 0)
                p.line(56, 2)
                p.line(51, 0)
                p.line(56, -2)
                p.closeSubpath()
                p.start(0, 61)
                p.line(-2, 56)
                p.line(0, 51)
                p.line(2, 56)
                p.closeSubpath()
                p.start(-61, 0)
                p.line(-56, -2)
                p.line(-51, 0)
                p.line(-56, 2)
                p.closeSubpath()
            },
            Layer(.rim, .backward, width: 1, alpha: 0.87, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(-10, -59)
                p.line(-10, -61)
                p.start(-5, -60)
                p.line(-5, -62)
                p.start(0, -61)
                p.line(0, -65)
                p.start(5, -60)
                p.line(5, -62)
                p.start(10, -59)
                p.line(10, -61)
                p.start(34.65, -48.79)
                p.line(36.06, -50.2)
                p.start(38.89, -45.96)
                p.line(40.31, -47.38)
                p.start(43.13, -43.13)
                p.line(45.96, -45.96)
                p.start(45.96, -38.89)
                p.line(47.38, -40.31)
                p.start(48.79, -34.65)
                p.line(50.2, -36.06)
                p.start(59, -10)
                p.line(61, -10)
                p.start(60, -5)
                p.line(62, -5)
                p.start(61, 0)
                p.line(65, 0)
                p.start(60, 5)
                p.line(62, 5)
                p.start(59, 10)
                p.line(61, 10)
                p.start(48.79, 34.65)
                p.line(50.2, 36.06)
                p.start(45.96, 38.89)
                p.line(47.38, 40.31)
                p.start(43.13, 43.13)
                p.line(45.96, 45.96)
                p.start(38.89, 45.96)
                p.line(40.31, 47.38)
                p.start(34.65, 48.79)
                p.line(36.06, 50.2)
                p.start(10, 59)
                p.line(10, 61)
                p.start(5, 60)
                p.line(5, 62)
                p.start(0, 61)
                p.line(0, 65)
                p.start(-5, 60)
                p.line(-5, 62)
                p.start(-10, 59)
                p.line(-10, 61)
                p.start(-34.65, 48.79)
                p.line(-36.06, 50.2)
                p.start(-38.89, 45.96)
                p.line(-40.31, 47.38)
                p.start(-43.13, 43.13)
                p.line(-45.96, 45.96)
                p.start(-45.96, 38.89)
                p.line(-47.38, 40.31)
                p.start(-48.79, 34.65)
                p.line(-50.2, 36.06)
                p.start(-59, 10)
                p.line(-61, 10)
                p.start(-60, 5)
                p.line(-62, 5)
                p.start(-61, 0)
                p.line(-65, 0)
                p.start(-60, -5)
                p.line(-62, -5)
                p.start(-59, -10)
                p.line(-61, -10)
                p.start(-48.79, -34.65)
                p.line(-50.2, -36.06)
                p.start(-45.96, -38.89)
                p.line(-47.38, -40.31)
                p.start(-43.13, -43.13)
                p.line(-45.96, -45.96)
                p.start(-38.89, -45.96)
                p.line(-40.31, -47.38)
                p.start(-34.65, -48.79)
                p.line(-36.06, -50.2)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(15, 24)
                p.line(29, 9)
                p.cubic(60, 9, 87, 7, 100, 5)
                p.cubic(113, 7, 140, 9, 171, 9)
                p.line(185, 24)
                p.line(171, 39)
                p.cubic(140, 39, 113, 41, 100, 43)
                p.cubic(87, 41, 60, 39, 29, 39)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.15, alpha: 0.95) { p in
                p.start(15, 24)
                p.line(29, 9)
                p.cubic(60, 9, 87, 7, 100, 5)
                p.cubic(113, 7, 140, 9, 171, 9)
                p.line(185, 24)
                p.line(171, 39)
                p.cubic(140, 39, 113, 41, 100, 43)
                p.cubic(87, 41, 60, 39, 29, 39)
                p.closeSubpath()
            },
            Layer(.aura, width: 1.8, alpha: 0.99) { p in
                p.start(63, 9)
                p.cubic(-3, -6, -11, 48, 42, 36)
                p.start(63, 39)
                p.cubic(-3, 54, -11, 0, 42, 12)
                p.start(137, 9)
                p.cubic(203, -6, 211, 48, 158, 36)
                p.start(137, 39)
                p.cubic(203, 54, 211, 0, 158, 12)
            },
            Layer(.moonbeam, width: 0.95, alpha: 0.92) { p in
                p.start(28, 11)
                p.cubic(7, 13, 9, 37, 27, 37)
                p.quad(34, 37, 40, 33)
                p.start(172, 11)
                p.cubic(193, 13, 191, 37, 173, 37)
                p.quad(166, 37, 160, 33)
            },
            Layer(.nimbus, .flickerA, alpha: 0.75) { p in
                p.disc(21, 24, 21, 19)
            },
            Layer(.nimbus, .flickerA, alpha: 0.75) { p in
                p.disc(179, 24, 21, 19)
            },
            Layer(.silk, .flickerB, alpha: 0.99) { p in
                p.start(22, 13)
                p.line(28, 24)
                p.line(22, 35)
                p.line(16, 24)
                p.closeSubpath()
                p.start(178, 13)
                p.line(172, 24)
                p.line(178, 35)
                p.line(184, 24)
                p.closeSubpath()
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(22, 24, 8.5)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(22, 24, 5)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(178, 24, 8.5)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(178, 24, 5)
            },
            Layer(.rim, .trailOfStars, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(24, 12)
                p.cubic(4, 17, 12, 48, 65, 39)
                p.quad(100, 46, 141, 39)
                p.quad(188, 43, 188, 23)
            },
            Layer(.light, .trailOfStars, width: 1.1, alpha: 0.98) { p in
                p.start(24, 12)
                p.cubic(4, 17, 12, 48, 65, 39)
                p.quad(100, 46, 141, 39)
                p.quad(188, 43, 188, 23)
            }
        ])

    // Bích Thủy · ripple
    static let water = FrameArt("08243B", "125480", "52D6FC", "D9FFFD",
        ring: [
            Layer(.silk, width: 1.8, alpha: 0.84) { p in
                p.disc(0, 0, 51, 51)
            },
            Layer(.rim, width: 2, alpha: 0.3) { p in
                p.disc(0, 0, 54, 54)
            },
            Layer(.aura, .floating, alpha: 0.82) { p in
                p.start(-52, -20)
                p.quad(-49, -1, -59, -2)
                p.quad(-63, 6, -54, 8)
                p.quad(-50, 7, -53, 4)
                p.cubic(-61, 13, -48, 34, -29, 45)
                p.quad(-61, 38, -64, 1)
                p.quad(-61, 3, -58, -5)
                p.closeSubpath()
                p.start(52, -20)
                p.quad(49, -1, 59, -2)
                p.quad(63, 6, 54, 8)
                p.quad(50, 7, 53, 4)
                p.cubic(61, 13, 48, 34, 29, 45)
                p.quad(61, 38, 64, 1)
                p.quad(61, 3, 58, -5)
                p.closeSubpath()
            },
            Layer(.light, .glyph, alpha: 0.79) { p in
                p.start(-51, 9)
                p.quad(-49, 25, -38, 34)
                p.quad(-48, 30, -51, 21)
                p.quad(-57, 24, -58, 14)
                p.quad(-54, 21, -51, 9)
                p.closeSubpath()
                p.start(51, 9)
                p.quad(49, 25, 38, 34)
                p.quad(48, 30, 51, 21)
                p.quad(57, 24, 58, 14)
                p.quad(54, 21, 51, 9)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.45, alpha: 0.95) { p in
                p.disc(0, 54, 20, 3)
            },
            Layer(.light, .pool, width: 1.95, pivot: CGPoint(x: 0, y: 54)) { p in
                p.disc(0, 54, 32, 6)
            },
            Layer(.rim, .afterwave, width: 2, pivot: CGPoint(x: 0, y: 55)) { p in
                p.disc(0, 55, 37, 10)
            },
            Layer(.aura, .drop, alpha: 0.94) { p in
                p.start(0, 36.86)
                p.cubic(0.74, 40.56, 5.92, 45, 5.18, 48.7)
                p.cubic(4.44, 54.62, -4.44, 54.62, -5.18, 48.7)
                p.quad(-5.92, 45.74, 0, 36.86)
                p.closeSubpath()
            },
            Layer(.light, .drop, width: 1.4, alpha: 0.95) { p in
                p.start(-2.96, 46.48)
                p.quad(-3.7, 49.44, -0.74, 50.18)
            },
            Layer(.nimbus, .flickerB, alpha: 0.85) { p in
                p.disc(0, -53, 19, 15)
            },
            Layer(.nimbus, .flickerA, alpha: 0.7) { p in
                p.disc(0, 54, 33, 11)
            },
            Layer(.aura, .floating, alpha: 0.94) { p in
                p.start(0, -64.01)
                p.cubic(0.91, -59.46, 7.28, -54, 6.37, -49.45)
                p.cubic(5.46, -42.17, -5.46, -42.17, -6.37, -49.45)
                p.quad(-7.28, -53.09, 0, -64.01)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 1.4, alpha: 0.95) { p in
                p.start(-3.64, -52.18)
                p.quad(-4.55, -48.54, -0.91, -47.63)
            },
            Layer(.light, .lightOne, alpha: 0.96) { p in
                p.disc(-58, -15, 2.1, 2.1)
                p.disc(-57, 22, 1.4, 1.4)
                p.start(55.9, -15)
                p.cubic(55.9, -13.84, 56.84, -12.9, 58, -12.9)
                p.cubic(59.16, -12.9, 60.1, -13.84, 60.1, -15)
                p.cubic(60.1, -16.16, 59.16, -17.1, 58, -17.1)
                p.cubic(56.84, -17.1, 55.9, -16.16, 55.9, -15)
                p.closeSubpath()
                p.start(55.6, 22)
                p.cubic(55.6, 22.77, 56.23, 23.4, 57, 23.4)
                p.cubic(57.77, 23.4, 58.4, 22.77, 58.4, 22)
                p.cubic(58.4, 21.23, 57.77, 20.6, 57, 20.6)
                p.cubic(56.23, 20.6, 55.6, 21.23, 55.6, 22)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(7, 24)
                p.cubic(7, 5, 41, 4, 67, 8)
                p.quad(97, 11, 121, 8)
                p.cubic(167, 2, 193, 11, 193, 23)
                p.cubic(193, 40, 165, 45, 132, 40)
                p.quad(101, 36, 71, 40)
                p.cubic(34, 45, 7, 41, 7, 24)
                p.closeSubpath()
            },
            Layer(.aura, width: 1.15, alpha: 0.95) { p in
                p.start(7, 24)
                p.cubic(7, 5, 41, 4, 67, 8)
                p.quad(97, 11, 121, 8)
                p.cubic(167, 2, 193, 11, 193, 23)
                p.cubic(193, 40, 165, 45, 132, 40)
                p.quad(101, 36, 71, 40)
                p.cubic(34, 45, 7, 41, 7, 24)
                p.closeSubpath()
            },
            Layer(.aura, .floating, alpha: 0.92) { p in
                p.start(4, 29)
                p.cubic(0, 19, 12, 12, 18, 20)
                p.quad(10, 16, 10, 24)
                p.quad(15, 30, 30, 27)
                p.quad(22, 35, 41, 35)
                p.quad(10, 45, 4, 29)
                p.closeSubpath()
                p.start(196, 29)
                p.cubic(200, 19, 188, 12, 182, 20)
                p.quad(190, 16, 190, 24)
                p.quad(185, 30, 170, 27)
                p.quad(178, 35, 159, 35)
                p.quad(190, 45, 196, 29)
                p.closeSubpath()
            },
            Layer(.nimbus, .flickerA, alpha: 0.76) { p in
                p.disc(25, 19, 23, 23)
            },
            Layer(.nimbus, .flickerA, alpha: 0.76) { p in
                p.disc(175, 19, 23, 23)
            },
            Layer(.aura, .glyph, alpha: 0.94) { p in
                p.start(24, 11.08)
                p.cubic(24.72, 14.68, 29.76, 19, 29.04, 22.6)
                p.cubic(28.32, 28.36, 19.68, 28.36, 18.96, 22.6)
                p.quad(18.24, 19.72, 24, 11.08)
                p.closeSubpath()
            },
            Layer(.light, .glyph, width: 1.4, alpha: 0.95) { p in
                p.start(21.12, 20.44)
                p.quad(20.4, 23.32, 23.28, 24.04)
            },
            Layer(.aura, .glyph, alpha: 0.94) { p in
                p.start(176, 11.08)
                p.cubic(176.72, 14.68, 181.76, 19, 181.04, 22.6)
                p.cubic(180.32, 28.36, 171.68, 28.36, 170.96, 22.6)
                p.quad(170.24, 19.72, 176, 11.08)
                p.closeSubpath()
            },
            Layer(.light, .glyph, width: 1.4, alpha: 0.95) { p in
                p.start(173.12, 20.44)
                p.quad(172.4, 23.32, 175.28, 24.04)
            },
            Layer(.rim, .pool, width: 1.7, pivot: CGPoint(x: 100, y: 40)) { p in
                p.disc(100, 40, 28, 5)
            },
            Layer(.light, .afterwave, width: 1, pivot: CGPoint(x: 100, y: 40)) { p in
                p.disc(100, 40, 40, 7)
            },
            Layer(.rim, .shimmer, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(7, 28)
                p.quad(10, 44, 50, 41)
                p.quad(104, 35, 168, 41)
                p.quad(188, 40, 194, 26)
            },
            Layer(.light, .shimmer, width: 1.1, alpha: 0.98) { p in
                p.start(7, 28)
                p.quad(10, 44, 50, 41)
                p.quad(104, 35, 168, 41)
                p.quad(188, 40, 194, 26)
            }
        ])

    // Huyết Tâm · heartbeat
    static let heart = FrameArt("340D2A", "861E43", "FF5066", "FFD5C4",
        ring: [
            Layer(.silk, width: 1.7, alpha: 0.84) { p in
                p.disc(0, 0, 51, 51)
            },
            Layer(.rim, width: 6, alpha: 0.2) { p in
                p.disc(0, 0, 54, 54)
            },
            Layer(.aura, .flickerB, alpha: 0.94) { p in
                p.start(-5, 53)
                p.cubic(-55, 51, -70, 6, -52, -20)
                p.cubic(-56, -4, -53, 19, -35, 27)
                p.quad(-49, 26, -53, 19)
                p.quad(-43, 38, -29, 41)
                p.quad(-36, 38, -35, 34)
                p.quad(-29, 41, -5, 53)
                p.closeSubpath()
                p.start(5, 53)
                p.cubic(55, 51, 70, 6, 52, -20)
                p.cubic(56, -4, 53, 19, 35, 27)
                p.quad(49, 26, 53, 19)
                p.quad(43, 38, 29, 41)
                p.quad(36, 38, 35, 34)
                p.quad(29, 41, 5, 53)
                p.closeSubpath()
            },
            Layer(.rim, .lifeblood, width: 3.5, alpha: 0.53) { p in
                p.start(-62, -18)
                p.line(-55, -18)
                p.line(-52, -23)
                p.line(-48, -9)
                p.line(-44, -17)
                p.line(-40, -17)
                p.start(62, -18)
                p.line(55, -18)
                p.line(52, -23)
                p.line(48, -9)
                p.line(44, -17)
                p.line(40, -17)
            },
            Layer(.light, width: 1.6, alpha: 0.95) { p in
                p.start(-62, -18)
                p.line(-55, -18)
                p.line(-52, -23)
                p.line(-48, -9)
                p.line(-44, -17)
                p.line(-40, -17)
                p.start(62, -18)
                p.line(55, -18)
                p.line(52, -23)
                p.line(48, -9)
                p.line(44, -17)
                p.line(40, -17)
            },
            Layer(.nimbus, .lifeblood, alpha: 0.92) { p in
                p.disc(0, 51, 29, 17)
            },
            Layer(.rim, .lifeblood, width: 5, alpha: 0.22) { p in
                p.start(0, 62.99)
                p.cubic(-3.27, 59.72, -17.44, 49.91, -10.9, 42.28)
                p.quad(-5.45, 36.83, 0, 43.37)
                p.quad(5.45, 36.83, 10.9, 42.28)
                p.cubic(17.44, 49.91, 3.27, 59.72, 0, 62.99)
                p.closeSubpath()
            },
            Layer(.rim, .sparkBeat, pivot: CGPoint(x: 0, y: 51)) { p in
                p.start(0, 62.99)
                p.cubic(-3.27, 59.72, -17.44, 49.91, -10.9, 42.28)
                p.quad(-5.45, 36.83, 0, 43.37)
                p.quad(5.45, 36.83, 10.9, 42.28)
                p.cubic(17.44, 49.91, 3.27, 59.72, 0, 62.99)
                p.closeSubpath()
            },
            Layer(.blush, .sparkBeat, alpha: 0.95, pivot: CGPoint(x: 0, y: 51)) { p in
                p.start(-10.9, 43.37)
                p.line(-6.54, 52.09)
                p.line(0, 62.99)
                p.line(0, 45.55)
                p.line(-4.36, 47.73)
                p.closeSubpath()
                p.start(0, 45.55)
                p.line(7.63, 43.37)
                p.line(4.36, 51)
                p.closeSubpath()
            },
            Layer(.light, .sparkBeat, width: 1.5, alpha: 0.98, pivot: CGPoint(x: 0, y: 51)) { p in
                p.start(-8.72, 45.55)
                p.quad(-6.54, 41.19, -3.27, 44.46)
                p.start(2.18, 45.55)
                p.quad(5.45, 41.19, 8.72, 44.46)
            },
            Layer(.rim, .lifeblood, alpha: 0.97) { p in
                p.disc(-18, -52, 2, 2)
                p.disc(-25, -49, 1, 1)
                p.start(16, -52)
                p.cubic(16, -50.9, 16.9, -50, 18, -50)
                p.cubic(19.1, -50, 20, -50.9, 20, -52)
                p.cubic(20, -53.1, 19.1, -54, 18, -54)
                p.cubic(16.9, -54, 16, -53.1, 16, -52)
                p.closeSubpath()
                p.start(24, -49)
                p.cubic(24, -48.45, 24.45, -48, 25, -48)
                p.cubic(25.55, -48, 26, -48.45, 26, -49)
                p.cubic(26, -49.55, 25.55, -50, 25, -50)
                p.cubic(24.45, -50, 24, -49.55, 24, -49)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(2, 24)
                p.quad(18, 7, 42, 7)
                p.quad(77, 7, 100, 10)
                p.quad(123, 7, 158, 7)
                p.quad(182, 7, 198, 24)
                p.quad(171, 42, 154, 41)
                p.quad(123, 38, 100, 43)
                p.quad(77, 38, 46, 41)
                p.quad(29, 42, 2, 24)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.15, alpha: 0.95) { p in
                p.start(2, 24)
                p.quad(18, 7, 42, 7)
                p.quad(77, 7, 100, 10)
                p.quad(123, 7, 158, 7)
                p.quad(182, 7, 198, 24)
                p.quad(171, 42, 154, 41)
                p.quad(123, 38, 100, 43)
                p.quad(77, 38, 46, 41)
                p.quad(29, 42, 2, 24)
                p.closeSubpath()
            },
            Layer(.light, .lifeblood, width: 1.43) { p in
                p.start(3, 25)
                p.line(12, 25)
                p.line(16, 14)
                p.line(22, 33)
                p.line(27, 22)
                p.line(34, 22)
                p.start(197, 25)
                p.line(188, 25)
                p.line(184, 14)
                p.line(178, 33)
                p.line(173, 22)
                p.line(166, 22)
            },
            Layer(.rim, alpha: 0.7) { p in
                p.start(8, 12)
                p.quad(25, 3, 66, 7)
                p.quad(16, 9, 15, 19)
                p.closeSubpath()
                p.start(192, 12)
                p.quad(175, 3, 134, 7)
                p.quad(184, 9, 185, 19)
                p.closeSubpath()
            },
            Layer(.nimbus, .lifeblood, alpha: 0.92) { p in
                p.disc(100, 34, 25, 16)
            },
            Layer(.rim, .lifeblood, width: 5, alpha: 0.22) { p in
                p.start(100, 45.81)
                p.cubic(97.87, 43.68, 88.64, 37.29, 92.9, 32.32)
                p.quad(96.45, 28.77, 100, 33.03)
                p.quad(103.55, 28.77, 107.1, 32.32)
                p.cubic(111.36, 37.29, 102.13, 43.68, 100, 45.81)
                p.closeSubpath()
            },
            Layer(.rim, .sparkBeat, pivot: CGPoint(x: 100, y: 38)) { p in
                p.start(100, 45.81)
                p.cubic(97.87, 43.68, 88.64, 37.29, 92.9, 32.32)
                p.quad(96.45, 28.77, 100, 33.03)
                p.quad(103.55, 28.77, 107.1, 32.32)
                p.cubic(111.36, 37.29, 102.13, 43.68, 100, 45.81)
                p.closeSubpath()
            },
            Layer(.blush, .sparkBeat, alpha: 0.95, pivot: CGPoint(x: 100, y: 38)) { p in
                p.start(92.9, 33.03)
                p.line(95.74, 38.71)
                p.line(100, 45.81)
                p.line(100, 34.45)
                p.line(97.16, 35.87)
                p.closeSubpath()
                p.start(100, 34.45)
                p.line(104.97, 33.03)
                p.line(102.84, 38)
                p.closeSubpath()
            },
            Layer(.light, .sparkBeat, width: 1.5, alpha: 0.98, pivot: CGPoint(x: 100, y: 38)) { p in
                p.start(94.32, 34.45)
                p.quad(95.74, 31.61, 97.87, 33.74)
                p.start(101.42, 34.45)
                p.quad(103.55, 31.61, 105.68, 33.74)
            }
        ])

    // Tinh Hà · starlight
    static let galaxy = FrameArt("161234", "493385", "BBA2FF", "FFF8D8",
        ring: [
            Layer(.silk, width: 1.9, alpha: 0.84) { p in
                p.disc(0, 0, 51.7, 51.7)
            },
            Layer(.enamel, width: 4, alpha: 0.46) { p in
                p.disc(0, 0, 53, 53)
            },
            Layer(.nimbus, .lightTwo, alpha: 0.91) { p in
                p.disc(29, -45, 20, 19)
            },
            Layer(.nimbus, .lightOne, alpha: 0.91) { p in
                p.disc(-42, 36, 20, 19)
            },
            Layer(.nimbus, .lightTwo, alpha: 0.7) { p in
                p.disc(-3, 51, 28, 15)
            },
            Layer(.veil, alpha: 0.92) { p in
                p.start(-60, 24)
                p.cubic(-44, 51, -8, 58, 31, 41)
                p.cubic(-2, 65, -44, 63, -60, 24)
                p.closeSubpath()
                p.start(-42, -33)
                p.cubic(-14, -70, 35, -65, 51, -23)
                p.quad(13, -68, -42, -33)
                p.closeSubpath()
            },
            Layer(.moonbeam, width: 0.97, alpha: 0.71) { p in
                p.start(-50, -10)
                p.line(-59, 5)
                p.line(-49, 21)
                p.line(-46, 37)
                p.line(-25, 47)
                p.start(20, -49)
                p.line(32, -50)
                p.line(46, -30)
                p.line(55, -20)
                p.line(49, 1)
            },
            Layer(.light, .backward, alpha: 0.95, pivot: CGPoint(x: 0, y: 0)) { p in
                p.twinkle(-55, 1, 2.4)
                p.disc(-55, 11, 1.1, 1.1)
                p.disc(-59, -9, 1.3, 1.3)
                p.start(-33.2, -43.87)
                p.quad(-34.7, -42.37, -33.94, -40.95)
                p.quad(-35.15, -42.01, -36.95, -40.88)
                p.quad(-35.45, -42.38, -36.21, -43.8)
                p.quad(-35, -42.75, -33.2, -43.87)
                p.closeSubpath()
                p.start(-42.21, -35.28)
                p.cubic(-42.68, -34.9, -43.37, -34.98, -43.75, -35.46)
                p.cubic(-44.13, -35.93, -44.05, -36.62, -43.58, -37)
                p.cubic(-43.1, -37.38, -42.41, -37.31, -42.03, -36.83)
                p.cubic(-41.65, -36.35, -41.73, -35.66, -42.21, -35.28)
                p.closeSubpath()
                p.start(-28.94, -50.72)
                p.cubic(-29.5, -50.27, -30.32, -50.37, -30.77, -50.93)
                p.cubic(-31.21, -51.49, -31.12, -52.31, -30.56, -52.76)
                p.cubic(-30, -53.2, -29.18, -53.11, -28.73, -52.55)
                p.cubic(-28.28, -51.99, -28.38, -51.17, -28.94, -50.72)
                p.closeSubpath()
                p.start(13.6, -53.31)
                p.quad(11.49, -53.55, 10.86, -52.07)
                p.quad(10.93, -53.67, 8.92, -54.38)
                p.quad(11.03, -54.14, 11.67, -55.62)
                p.quad(11.6, -54.01, 13.6, -53.31)
                p.closeSubpath()
                p.start(1.27, -55)
                p.cubic(0.67, -55.13, 0.31, -55.72, 0.44, -56.31)
                p.cubic(0.58, -56.91, 1.16, -57.28, 1.76, -57.14)
                p.cubic(2.35, -57.01, 2.72, -56.42, 2.59, -55.82)
                p.cubic(2.45, -55.23, 1.86, -54.86, 1.27, -55)
                p.closeSubpath()
                p.start(21.61, -54.25)
                p.cubic(20.91, -54.41, 20.48, -55.11, 20.64, -55.81)
                p.cubic(20.8, -56.51, 21.49, -56.95, 22.19, -56.79)
                p.cubic(22.89, -56.63, 23.33, -55.93, 23.17, -55.23)
                p.cubic(23.01, -54.53, 22.32, -54.09, 21.61, -54.25)
                p.closeSubpath()
                p.start(50.16, -22.6)
                p.quad(49.03, -24.4, 47.48, -23.97)
                p.quad(48.78, -24.92, 48.08, -26.93)
                p.quad(49.21, -25.13, 50.76, -25.55)
                p.quad(49.46, -24.61, 50.16, -22.6)
                p.closeSubpath()
                p.start(43.79, -33.3)
                p.cubic(43.52, -33.85, 43.75, -34.5, 44.3, -34.77)
                p.cubic(44.85, -35.03, 45.51, -34.8, 45.77, -34.25)
                p.cubic(46.04, -33.7, 45.81, -33.05, 45.26, -32.78)
                p.cubic(44.71, -32.52, 44.05, -32.75, 43.79, -33.3)
                p.closeSubpath()
                p.start(55.89, -16.93)
                p.cubic(55.58, -17.58, 55.85, -18.35, 56.5, -18.66)
                p.cubic(57.15, -18.97, 57.92, -18.7, 58.23, -18.05)
                p.cubic(58.55, -17.41, 58.27, -16.63, 57.63, -16.32)
                p.cubic(56.98, -16.01, 56.2, -16.28, 55.89, -16.93)
                p.closeSubpath()
                p.start(48.95, 25.12)
                p.quad(49.65, 23.12, 48.35, 22.17)
                p.quad(49.9, 22.6, 51.03, 20.8)
                p.quad(50.33, 22.81, 51.63, 23.75)
                p.quad(50.08, 23.33, 48.95, 25.12)
                p.closeSubpath()
                p.start(53.33, 13.48)
                p.cubic(53.6, 12.93, 54.25, 12.7, 54.8, 12.96)
                p.cubic(55.35, 13.23, 55.58, 13.88, 55.32, 14.43)
                p.cubic(55.05, 14.98, 54.4, 15.21, 53.85, 14.94)
                p.cubic(53.3, 14.68, 53.07, 14.03, 53.33, 13.48)
                p.closeSubpath()
                p.start(48.08, 33.14)
                p.cubic(48.39, 32.5, 49.17, 32.22, 49.82, 32.54)
                p.cubic(50.46, 32.85, 50.74, 33.62, 50.42, 34.27)
                p.cubic(50.11, 34.92, 49.34, 35.19, 48.69, 34.88)
                p.cubic(48.04, 34.57, 47.77, 33.79, 48.08, 33.14)
                p.closeSubpath()
                p.start(10.87, 53.93)
                p.quad(12.88, 53.23, 12.81, 51.62)
                p.quad(13.44, 53.1, 15.55, 52.86)
                p.quad(13.55, 53.57, 13.62, 55.17)
                p.quad(12.98, 53.7, 10.87, 53.93)
                p.closeSubpath()
                p.start(22.72, 50.1)
                p.cubic(23.31, 49.97, 23.9, 50.33, 24.04, 50.93)
                p.cubic(24.17, 51.52, 23.8, 52.11, 23.21, 52.25)
                p.cubic(22.61, 52.38, 22.03, 52.01, 21.89, 51.42)
                p.cubic(21.75, 50.82, 22.12, 50.24, 22.72, 50.1)
                p.closeSubpath()
                p.start(4.07, 58.26)
                p.cubic(4.77, 58.1, 5.46, 58.53, 5.62, 59.23)
                p.cubic(5.78, 59.94, 5.35, 60.63, 4.64, 60.79)
                p.cubic(3.94, 60.95, 3.25, 60.51, 3.09, 59.81)
                p.cubic(2.93, 59.11, 3.36, 58.42, 4.07, 58.26)
                p.closeSubpath()
                p.start(-35.39, 42.13)
                p.quad(-33.59, 43.26, -32.38, 42.2)
                p.quad(-33.13, 43.62, -31.63, 45.12)
                p.quad(-33.43, 43.99, -34.64, 45.05)
                p.quad(-33.89, 43.63, -35.39, 42.13)
                p.closeSubpath()
                p.start(-25.01, 49)
                p.cubic(-24.53, 49.38, -24.45, 50.07, -24.83, 50.54)
                p.cubic(-25.21, 51.02, -25.9, 51.1, -26.38, 50.72)
                p.cubic(-26.85, 50.34, -26.93, 49.65, -26.55, 49.17)
                p.cubic(-26.17, 48.7, -25.48, 48.62, -25.01, 49)
                p.closeSubpath()
                p.start(-43.01, 39.5)
                p.cubic(-42.45, 39.95, -42.36, 40.76, -42.81, 41.33)
                p.cubic(-43.25, 41.89, -44.07, 41.98, -44.63, 41.53)
                p.cubic(-45.2, 41.08, -45.29, 40.27, -44.84, 39.71)
                p.cubic(-44.39, 39.14, -43.57, 39.05, -43.01, 39.5)
                p.closeSubpath()
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(-59, 5, 8.5)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(-59, 5, 5)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(-46, 37, 11.9)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(-46, 37, 7)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(-25, 47, 5.95)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(-25, 47, 3.5)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(31, -49, 17)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(31, -49, 10)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(46, -30, 6.12)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(46, -30, 3.6)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(55, -20, 8.5)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(55, -20, 5)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(1, 54, 8.5)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(1, 54, 5)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(5, 27)
                p.quad(21, 11, 47, 9)
                p.quad(80, 5, 122, 7)
                p.cubic(164, 7, 192, 11, 196, 24)
                p.quad(181, 27, 166, 37)
                p.cubic(127, 45, 38, 41, 27, 37)
                p.closeSubpath()
            },
            Layer(.veil, width: 1.15, alpha: 0.95) { p in
                p.start(5, 27)
                p.quad(21, 11, 47, 9)
                p.quad(80, 5, 122, 7)
                p.cubic(164, 7, 192, 11, 196, 24)
                p.quad(181, 27, 166, 37)
                p.cubic(127, 45, 38, 41, 27, 37)
                p.closeSubpath()
            },
            Layer(.moonbeam, width: 0.86, alpha: 0.9) { p in
                p.start(4, 32)
                p.line(20, 15)
                p.line(33, 21)
                p.line(53, 9)
                p.start(144, 39)
                p.line(159, 34)
                p.line(175, 23)
                p.line(188, 29)
                p.line(197, 14)
            },
            Layer(.white, .flickerA, alpha: 0.92) { p in
                p.disc(38, 15, 1, 1)
                p.disc(28, 33, 1.6, 1.6)
                p.disc(50, 35, 1, 1)
                p.twinkle(6, 18, 2.4)
                p.start(161, 15)
                p.cubic(161, 15.55, 161.45, 16, 162, 16)
                p.cubic(162.55, 16, 163, 15.55, 163, 15)
                p.cubic(163, 14.45, 162.55, 14, 162, 14)
                p.cubic(161.45, 14, 161, 14.45, 161, 15)
                p.closeSubpath()
                p.start(170.4, 33)
                p.cubic(170.4, 33.88, 171.12, 34.6, 172, 34.6)
                p.cubic(172.88, 34.6, 173.6, 33.88, 173.6, 33)
                p.cubic(173.6, 32.12, 172.88, 31.4, 172, 31.4)
                p.cubic(171.12, 31.4, 170.4, 32.12, 170.4, 33)
                p.closeSubpath()
                p.start(149, 35)
                p.cubic(149, 35.55, 149.45, 36, 150, 36)
                p.cubic(150.55, 36, 151, 35.55, 151, 35)
                p.cubic(151, 34.45, 150.55, 34, 150, 34)
                p.cubic(149.45, 34, 149, 34.45, 149, 35)
                p.closeSubpath()
                p.start(194, 15.6)
                p.quad(193.76, 17.71, 192.18, 18)
                p.quad(193.76, 18.29, 194, 20.4)
                p.quad(194.24, 18.29, 195.82, 18)
                p.quad(194.24, 17.71, 194, 15.6)
                p.closeSubpath()
            },
            Layer(.nimbus, .lightOne, alpha: 0.9) { p in
                p.disc(20, 18, 28, 19)
            },
            Layer(.nimbus, .lightTwo, alpha: 0.9) { p in
                p.disc(177, 24, 29, 22)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(20, 16, 17)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(20, 16, 10)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(34, 22, 6.46)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(34, 22, 3.8)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(176, 23, 17)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(176, 23, 10)
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(190, 28, 6.8)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(190, 28, 4)
            },
            Layer(.rim, .lightTwo, alpha: 0.28) { p in
                p.twinkle(137, 7, 6.8)
            },
            Layer(.light, .lightTwo, alpha: 0.99) { p in
                p.twinkle(137, 7, 4)
            },
            Layer(.rim, .trailOfStars, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(7, 32)
                p.line(20, 15)
                p.line(33, 21)
                p.line(53, 9)
                p.quad(131, 2, 180, 15)
            },
            Layer(.light, .trailOfStars, width: 1.1, alpha: 0.98) { p in
                p.start(7, 32)
                p.line(20, 15)
                p.line(33, 21)
                p.line(53, 9)
                p.quad(131, 2, 180, 15)
            }
        ])

    // Lôi Đình · lightning_flash
    static let thunder = FrameArt("201C31", "6B3C20", "FFB321", "FFFAC4",
        ring: [
            Layer(.rim, width: 1.6, alpha: 0.84) { p in
                p.disc(0, 0, 51.7, 51.7)
            },
            Layer(.sunbeam, width: 3, alpha: 0.36) { p in
                p.disc(0, 0, 54, 54)
            },
            Layer(.nimbus, .flickerA, alpha: 0.72) { p in
                p.disc(-47, -23, 19, 27)
            },
            Layer(.nimbus, .flickerA, alpha: 0.72) { p in
                p.disc(47, 23, 19, 27)
            },
            Layer(.aura, alpha: 0.98) { p in
                p.start(-16, -62)
                p.line(-52, -29)
                p.line(-39, -31)
                p.line(-65, 13)
                p.line(-48, 3)
                p.line(-55, 28)
                p.line(-31, -9)
                p.line(-48, -4)
                p.line(-27, -35)
                p.line(-42, -32)
                p.closeSubpath()
                p.start(16, 62)
                p.line(52, 29)
                p.line(39, 31)
                p.line(65, -13)
                p.line(48, -3)
                p.line(55, -28)
                p.line(31, 9)
                p.line(48, 4)
                p.line(27, 35)
                p.line(42, 32)
                p.closeSubpath()
            },
            Layer(.light, width: 1.45, alpha: 0.88) { p in
                p.start(-18, -61)
                p.line(-47, -30)
                p.line(-34, -33)
                p.line(-57, 4)
                p.line(-43, -3)
                p.line(-55, 28)
                p.start(18, 61)
                p.line(47, 30)
                p.line(34, 33)
                p.line(57, -4)
                p.line(43, 3)
                p.line(55, -28)
            },
            Layer(.rim, .flickerA, alpha: 0.95) { p in
                p.start(-42, -31)
                p.line(-65, -19)
                p.line(-58, -30)
                p.line(-39, -40)
                p.closeSubpath()
                p.start(-56, 2)
                p.line(-66, 23)
                p.line(-57, 16)
                p.closeSubpath()
                p.start(42, 31)
                p.line(65, 19)
                p.line(58, 30)
                p.line(39, 40)
                p.closeSubpath()
                p.start(56, -2)
                p.line(66, -23)
                p.line(57, -16)
                p.closeSubpath()
            },
            Layer(.sunbeam, .rift, width: 5.5, alpha: 0.33) { p in
                p.start(-18, -61)
                p.line(-47, -30)
                p.line(-34, -33)
                p.line(-57, 4)
                p.line(-43, -3)
                p.line(-55, 28)
                p.start(18, 61)
                p.line(47, 30)
                p.line(34, 33)
                p.line(57, -4)
                p.line(43, 3)
                p.line(55, -28)
            },
            Layer(.white, .rift, width: 2.5, alpha: 0.99) { p in
                p.start(-18, -61)
                p.line(-47, -30)
                p.line(-34, -33)
                p.line(-57, 4)
                p.line(-43, -3)
                p.line(-55, 28)
                p.start(18, 61)
                p.line(47, 30)
                p.line(34, 33)
                p.line(57, -4)
                p.line(43, 3)
                p.line(55, -28)
            },
            Layer(.light, .rift, width: 1.21) { p in
                p.start(-26, -44)
                p.line(-16, -39)
                p.line(-4, -43)
                p.line(5, -39)
                p.start(-47, -9)
                p.line(-66, -9)
                p.start(-52, 13)
                p.line(-42, 10)
                p.line(-42, 20)
                p.line(-34, 22)
                p.start(26, 44)
                p.line(16, 39)
                p.line(4, 43)
                p.line(-5, 39)
                p.start(47, 9)
                p.line(66, 9)
                p.start(52, -13)
                p.line(42, -10)
                p.line(42, -20)
                p.line(34, -22)
            },
            Layer(.rim, .rift, alpha: 0.28) { p in
                p.twinkle(-49, -29, 13.6)
            },
            Layer(.light, .rift, alpha: 0.99) { p in
                p.twinkle(-49, -29, 8)
            },
            Layer(.rim, .rift, alpha: 0.28) { p in
                p.twinkle(49, 29, 13.6)
            },
            Layer(.light, .rift, alpha: 0.99) { p in
                p.twinkle(49, 29, 8)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(6, 33)
                p.line(28, 9)
                p.line(82, 9)
                p.line(97, 5)
                p.line(91, 9)
                p.line(166, 9)
                p.line(197, 15)
                p.line(172, 39)
                p.line(109, 39)
                p.line(100, 44)
                p.line(102, 39)
                p.line(33, 39)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.15, alpha: 0.95) { p in
                p.start(6, 33)
                p.line(28, 9)
                p.line(82, 9)
                p.line(97, 5)
                p.line(91, 9)
                p.line(166, 9)
                p.line(197, 15)
                p.line(172, 39)
                p.line(109, 39)
                p.line(100, 44)
                p.line(102, 39)
                p.line(33, 39)
                p.closeSubpath()
            },
            Layer(.nimbus, .flickerA, alpha: 0.85) { p in
                p.disc(22, 21, 28, 23)
            },
            Layer(.nimbus, .flickerA, alpha: 0.85) { p in
                p.disc(178, 26, 28, 23)
            },
            Layer(.aura) { p in
                p.start(9, 23)
                p.line(36, 2)
                p.line(29, 16)
                p.line(41, 14)
                p.line(12, 45)
                p.line(20, 27)
                p.line(5, 33)
                p.line(17, 21)
                p.closeSubpath()
                p.start(191, 25)
                p.line(164, 46)
                p.line(171, 32)
                p.line(159, 34)
                p.line(188, 3)
                p.line(180, 21)
                p.line(195, 15)
                p.line(183, 27)
                p.closeSubpath()
            },
            Layer(.light, width: 1.46, alpha: 0.92) { p in
                p.start(12, 35)
                p.line(30, 15)
                p.line(22, 19)
                p.line(33, 5)
                p.start(188, 13)
                p.line(170, 33)
                p.line(178, 29)
                p.line(167, 43)
            },
            Layer(.light, .rift, width: 2.5, alpha: 0.98) { p in
                p.start(3, 33)
                p.line(31, 7)
                p.line(76, 9)
                p.line(91, 5)
                p.line(84, 10)
                p.line(132, 7)
                p.line(148, 13)
                p.line(186, 11)
                p.line(161, 41)
            },
            Layer(.rim, .rift, alpha: 0.28) { p in
                p.twinkle(24, 20, 15.3)
            },
            Layer(.light, .rift, alpha: 0.99) { p in
                p.twinkle(24, 20, 9)
            },
            Layer(.rim, .rift, alpha: 0.28) { p in
                p.twinkle(171, 29, 17)
            },
            Layer(.light, .rift, alpha: 0.99) { p in
                p.twinkle(171, 29, 10)
            }
        ])

    // Đào Hoa · petal_orbit
    static let peach = FrameArt("361733", "83364A", "F891A6", "FFE5D8",
        ring: [
            Layer(.silk, width: 1.75, alpha: 0.84) { p in
                p.disc(0, 0, 51.6, 51.6)
            },
            Layer(.rim, width: 1.45, alpha: 0.85) { p in
                p.start(-3, 53)
                p.quad(-45, 49, -54, 15)
                p.quad(-54, 27, -39, 31)
                p.quad(-45, 27, -49, 18)
                p.start(-9, 53)
                p.quad(-21, 52, -33, 55)
                p.start(-50, 26)
                p.quad(-56, 28, -62, 27)
                p.start(3, -53)
                p.quad(45, -49, 54, -15)
                p.quad(54, -27, 39, -31)
                p.quad(45, -27, 49, -18)
                p.start(9, -53)
                p.quad(21, -52, 33, -55)
                p.start(50, -26)
                p.quad(56, -28, 62, -27)
            },
            Layer(.nimbus, .flickerA, alpha: 0.78) { p in
                p.disc(-39, 38, 19, 21)
            },
            Layer(.nimbus, .flickerB, alpha: 0.8) { p in
                p.disc(35, -42, 21, 19)
            },
            Layer(.leaf, .glyph, alpha: 0.88) { p in
                p.start(-43, 33)
                p.quad(-59, 29, -61, 12)
                p.quad(-51, 15, -43, 33)
                p.closeSubpath()
                p.start(-24, 50)
                p.quad(-43, 44, -46, 52)
                p.quad(-33, 57, -24, 50)
                p.closeSubpath()
                p.start(43, -33)
                p.quad(59, -29, 61, -12)
                p.quad(51, -15, 43, -33)
                p.closeSubpath()
                p.start(24, -50)
                p.quad(43, -44, 46, -52)
                p.quad(33, -57, 24, -50)
                p.closeSubpath()
            },
            Layer(.rim, .floating, alpha: 0.98) { p in
                p.start(-39, 38)
                p.quad(-44.18, 31.9, -39.14, 26.41)
                p.quad(-37.46, 24.58, -35.94, 27.33)
                p.quad(-33.19, 25.81, -32.74, 28.25)
                p.quad(-31.37, 35.57, -39, 38)
                p.closeSubpath()
                p.start(-39, 38)
                p.quad(-34.8, 31.19, -28.03, 34.29)
                p.quad(-25.77, 35.32, -27.91, 37.61)
                p.quad(-25.61, 39.75, -27.79, 40.94)
                p.quad(-34.33, 44.5, -39, 38)
                p.closeSubpath()
                p.start(-39, 38)
                p.quad(-31.22, 39.9, -32.08, 47.29)
                p.quad(-32.36, 49.75, -35.2, 48.43)
                p.quad(-36.52, 51.27, -38.33, 49.57)
                p.quad(-43.74, 44.45, -39, 38)
                p.closeSubpath()
                p.start(-39, 38)
                p.quad(-38.4, 45.98, -45.69, 47.45)
                p.quad(-48.13, 47.94, -47.75, 44.83)
                p.quad(-50.86, 44.45, -49.79, 42.21)
                p.quad(-46.6, 35.48, -39, 38)
                p.closeSubpath()
                p.start(-39, 38)
                p.quad(-46.41, 41.04, -50.07, 34.55)
                p.quad(-51.28, 32.39, -48.2, 31.79)
                p.quad(-48.8, 28.71, -46.34, 29.04)
                p.quad(-38.96, 30, -39, 38)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.79) { p in
                p.start(-38.69, 36.93)
                p.quad(-40.98, 32.81, -37.31, 28.09)
                p.quad(-36.86, 30.53, -34.11, 29.01)
                p.quad(-34.58, 34.65, -38.69, 36.93)
                p.closeSubpath()
                p.start(-37.89, 37.96)
                p.quad(-34.68, 34.52, -29.06, 36.54)
                p.quad(-31.23, 37.73, -28.94, 39.87)
                p.quad(-34.45, 41.18, -37.89, 37.96)
                p.closeSubpath()
                p.start(-38.62, 39.04)
                p.quad(-34.35, 41.03, -34.54, 47)
                p.quad(-36.35, 45.3, -37.67, 48.15)
                p.quad(-40.62, 43.31, -38.62, 39.04)
                p.closeSubpath()
                p.start(-39.88, 38.68)
                p.quad(-40.44, 43.36, -46.19, 45.03)
                p.quad(-45.12, 42.78, -48.24, 42.41)
                p.quad(-44.55, 38.11, -39.88, 38.68)
                p.closeSubpath()
                p.start(-39.92, 37.38)
                p.quad(-44.54, 38.28, -47.9, 33.33)
                p.quad(-45.45, 33.66, -46.04, 30.58)
                p.quad(-40.82, 32.75, -39.92, 37.38)
                p.closeSubpath()
            },
            Layer(.sunbeam, .floating) { p in
                p.disc(-39, 38, 2.22, 2.22)
            },
            Layer(.rim, .floating, alpha: 0.98) { p in
                p.start(-54, 23)
                p.quad(-57.66, 19.85, -55.18, 16.1)
                p.quad(-54.35, 14.86, -53.18, 16.35)
                p.quad(-51.69, 15.18, -51.19, 16.59)
                p.quad(-49.68, 20.83, -54, 23)
                p.closeSubpath()
                p.start(-54, 23)
                p.quad(-52.14, 18.54, -47.81, 19.75)
                p.quad(-46.37, 20.15, -47.42, 21.72)
                p.quad(-45.85, 22.78, -47.04, 23.69)
                p.quad(-50.6, 26.43, -54, 23)
                p.closeSubpath()
                p.start(-54, 23)
                p.quad(-49.18, 23.4, -49, 27.89)
                p.quad(-48.93, 29.38, -50.75, 28.86)
                p.quad(-51.27, 30.68, -52.51, 29.83)
                p.quad(-56.21, 27.29, -54, 23)
                p.closeSubpath()
                p.start(-54, 23)
                p.quad(-52.89, 27.7, -57.1, 29.27)
                p.quad(-58.51, 29.79, -58.57, 27.9)
                p.quad(-60.46, 27.96, -60.04, 26.53)
                p.quad(-58.77, 22.22, -54, 23)
                p.closeSubpath()
                p.start(-54, 23)
                p.quad(-58.13, 25.51, -60.92, 21.99)
                p.quad(-61.85, 20.81, -60.07, 20.17)
                p.quad(-60.72, 18.39, -59.22, 18.35)
                p.quad(-54.73, 18.23, -54, 23)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.79) { p in
                p.start(-53.92, 22.33)
                p.quad(-55.67, 20.1, -53.93, 16.93)
                p.quad(-53.43, 18.34, -51.94, 17.18)
                p.quad(-51.68, 20.58, -53.92, 22.33)
                p.closeSubpath()
                p.start(-53.34, 22.87)
                p.quad(-51.75, 20.52, -48.21, 21.19)
                p.quad(-49.39, 22.11, -47.82, 23.16)
                p.quad(-50.99, 24.46, -53.34, 22.87)
                p.closeSubpath()
                p.start(-53.67, 23.59)
                p.quad(-50.94, 24.37, -50.49, 27.95)
                p.quad(-51.73, 27.1, -52.25, 28.93)
                p.quad(-54.46, 26.32, -53.67, 23.59)
                p.closeSubpath()
                p.start(-54.46, 23.49)
                p.quad(-54.36, 26.33, -57.62, 27.87)
                p.quad(-57.2, 26.43, -59.09, 26.5)
                p.quad(-57.3, 23.59, -54.46, 23.49)
                p.closeSubpath()
                p.start(-54.61, 22.72)
                p.quad(-57.28, 23.69, -59.75, 21.06)
                p.quad(-58.25, 21.02, -58.9, 19.24)
                p.quad(-55.58, 20.04, -54.61, 22.72)
                p.closeSubpath()
            },
            Layer(.sunbeam, .floating) { p in
                p.disc(-54, 23, 1.34, 1.34)
            },
            Layer(.rim, .floating, alpha: 0.98) { p in
                p.start(35, -42)
                p.quad(27.79, -44.3, 29.08, -51.22)
                p.quad(29.51, -53.53, 32.11, -52.09)
                p.quad(33.55, -54.69, 35.13, -52.96)
                p.quad(39.9, -47.77, 35, -42)
                p.closeSubpath()
                p.start(35, -42)
                p.quad(34.96, -49.57, 41.94, -50.48)
                p.quad(44.27, -50.79, 43.7, -47.87)
                p.quad(46.62, -47.31, 45.47, -45.26)
                p.quad(42.01, -39.13, 35, -42)
                p.closeSubpath()
                p.start(35, -42)
                p.quad(42.19, -44.38, 45.21, -38.01)
                p.quad(46.22, -35.9, 43.28, -35.54)
                p.quad(43.64, -32.59, 41.33, -33.06)
                p.quad(34.43, -34.45, 35, -42)
                p.closeSubpath()
                p.start(35, -42)
                p.quad(39.48, -35.9, 34.37, -31.06)
                p.quad(32.66, -29.44, 31.41, -32.13)
                p.quad(28.72, -30.88, 28.45, -33.21)
                p.quad(27.64, -40.21, 35, -42)
                p.closeSubpath()
                p.start(35, -42)
                p.quad(30.58, -35.85, 24.39, -39.22)
                p.quad(22.33, -40.35, 24.51, -42.37)
                p.quad(22.49, -44.54, 24.62, -45.51)
                p.quad(31.02, -48.44, 35, -42)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.79) { p in
                p.start(34.71, -43.01)
                p.quad(30.81, -45.17, 31.39, -50.79)
                p.quad(32.97, -49.07, 34.41, -51.66)
                p.quad(36.87, -46.91, 34.71, -43.01)
                p.closeSubpath()
                p.start(35.87, -42.59)
                p.quad(36.72, -46.96, 42.25, -48.15)
                p.quad(41.1, -46.11, 44.01, -45.55)
                p.quad(40.24, -41.73, 35.87, -42.59)
                p.closeSubpath()
                p.start(35.83, -41.35)
                p.quad(40.25, -41.9, 43.09, -37.01)
                p.quad(40.79, -37.48, 41.15, -34.52)
                p.quad(36.37, -36.93, 35.83, -41.35)
                p.closeSubpath()
                p.start(34.64, -41.01)
                p.quad(36.53, -36.98, 32.76, -32.76)
                p.quad(32.49, -35.1, 29.79, -33.83)
                p.quad(30.6, -39.13, 34.64, -41.01)
                p.closeSubpath()
                p.start(33.95, -42.04)
                p.quad(30.69, -39, 25.52, -41.28)
                p.quad(27.65, -42.25, 25.63, -44.43)
                p.quad(30.91, -45.29, 33.95, -42.04)
                p.closeSubpath()
            },
            Layer(.sunbeam, .floating) { p in
                p.disc(35, -42, 2.1, 2.1)
            },
            Layer(.rim, .floating, alpha: 0.98) { p in
                p.start(17, -52)
                p.quad(13.93, -55.25, 16.58, -58.46)
                p.quad(17.47, -59.53, 18.39, -58.04)
                p.quad(19.88, -58.97, 20.21, -57.62)
                p.quad(21.18, -53.58, 17, -52)
                p.closeSubpath()
                p.start(17, -52)
                p.quad(19.15, -55.92, 23.01, -54.39)
                p.quad(24.3, -53.88, 23.18, -52.54)
                p.quad(24.52, -51.42, 23.34, -50.69)
                p.quad(19.8, -48.51, 17, -52)
                p.closeSubpath()
                p.start(17, -52)
                p.quad(21.4, -51.17, 21.13, -47.02)
                p.quad(21.05, -45.64, 19.42, -46.29)
                p.quad(18.77, -44.67, 17.71, -45.57)
                p.quad(14.55, -48.26, 17, -52)
                p.closeSubpath()
                p.start(17, -52)
                p.quad(17.57, -47.57, 13.54, -46.53)
                p.quad(12.2, -46.19, 12.32, -47.93)
                p.quad(10.57, -48.06, 11.1, -49.33)
                p.quad(12.68, -53.18, 17, -52)
                p.closeSubpath()
                p.start(17, -52)
                p.quad(12.96, -50.09, 10.73, -53.6)
                p.quad(9.99, -54.77, 11.69, -55.19)
                p.quad(11.26, -56.89, 12.65, -56.79)
                p.quad(16.79, -56.46, 17, -52)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.79) { p in
                p.start(17.14, -52.6)
                p.quad(15.75, -54.83, 17.65, -57.58)
                p.quad(17.98, -56.23, 19.46, -57.16)
                p.quad(19.37, -54, 17.14, -52.6)
                p.closeSubpath()
                p.start(17.62, -52.05)
                p.quad(19.31, -54.07, 22.5, -53.1)
                p.quad(21.32, -52.38, 22.67, -51.25)
                p.quad(19.63, -50.36, 17.62, -52.05)
                p.closeSubpath()
                p.start(17.24, -51.43)
                p.quad(19.68, -50.45, 19.75, -47.11)
                p.quad(18.69, -48.01, 18.04, -46.38)
                p.quad(16.25, -48.99, 17.24, -51.43)
                p.closeSubpath()
                p.start(16.53, -51.59)
                p.quad(16.35, -48.97, 13.2, -47.87)
                p.quad(13.73, -49.15, 11.97, -49.27)
                p.quad(13.91, -51.78, 16.53, -51.59)
                p.closeSubpath()
                p.start(16.47, -52.32)
                p.quad(13.92, -51.68, 11.9, -54.34)
                p.quad(13.28, -54.23, 12.86, -55.93)
                p.quad(15.83, -54.87, 16.47, -52.32)
                p.closeSubpath()
            },
            Layer(.sunbeam, .floating) { p in
                p.disc(17, -52, 1.24, 1.24)
            },
            Layer(.blush, .petalA, alpha: 0.98, pivot: CGPoint(x: -52, y: -24)) { p in
                p.start(-49.97, -28.57)
                p.quad(-47.84, -21.05, -53.12, -19.03)
                p.quad(-57.79, -23.29, -49.97, -28.57)
                p.closeSubpath()
            },
            Layer(.blush, .petalB, alpha: 0.98, pivot: CGPoint(x: 56, y: 1)) { p in
                p.start(61, 1.17)
                p.quad(54.83, 5.96, 50.97, 1.82)
                p.quad(53.18, -4.1, 61, 1.17)
                p.closeSubpath()
            },
            Layer(.blush, .petalA, alpha: 0.98, pivot: CGPoint(x: 30, y: 38)) { p in
                p.start(31.29, 33.17)
                p.quad(34.57, 40.26, 29.67, 43.09)
                p.quad(24.39, 39.6, 31.29, 33.17)
                p.closeSubpath()
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(7, 24)
                p.cubic(10, 8, 32, 4, 50, 8)
                p.quad(91, 11, 153, 7)
                p.quad(189, 5, 194, 22)
                p.quad(190, 42, 148, 40)
                p.quad(100, 36, 61, 41)
                p.quad(19, 44, 7, 24)
                p.closeSubpath()
            },
            Layer(.silk, width: 1.15, alpha: 0.95) { p in
                p.start(7, 24)
                p.cubic(10, 8, 32, 4, 50, 8)
                p.quad(91, 11, 153, 7)
                p.quad(189, 5, 194, 22)
                p.quad(190, 42, 148, 40)
                p.quad(100, 36, 61, 41)
                p.quad(19, 44, 7, 24)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.5, alpha: 0.86) { p in
                p.start(5, 43)
                p.quad(25, 41, 38, 22)
                p.start(20, 34)
                p.line(10, 22)
                p.start(158, 20)
                p.quad(184, 11, 196, 5)
                p.start(176, 15)
                p.line(182, 28)
            },
            Layer(.leaf, alpha: 0.93) { p in
                p.start(18, 33)
                p.quad(4, 33, 3, 18)
                p.quad(14, 19, 18, 33)
                p.closeSubpath()
                p.start(169, 19)
                p.quad(174, 34, 188, 34)
                p.quad(183, 24, 169, 19)
                p.closeSubpath()
            },
            Layer(.nimbus, .flickerA, alpha: 0.81) { p in
                p.disc(20, 24, 22, 22)
            },
            Layer(.nimbus, .flickerA, alpha: 0.81) { p in
                p.disc(178, 20, 22, 22)
            },
            Layer(.rim, .floating, alpha: 0.98) { p in
                p.start(23, 27)
                p.quad(16.59, 20.87, 21.5, 14.25)
                p.quad(23.14, 12.04, 25.14, 14.89)
                p.quad(27.99, 12.89, 28.77, 15.53)
                p.quad(31.12, 23.44, 23, 27)
                p.closeSubpath()
                p.start(23, 27)
                p.quad(26.84, 19.01, 34.66, 21.64)
                p.quad(37.27, 22.51, 35.18, 25.29)
                p.quad(37.96, 27.38, 35.7, 28.94)
                p.quad(28.9, 33.62, 23, 27)
                p.closeSubpath()
                p.start(23, 27)
                p.quad(31.8, 28.19, 31.7, 36.44)
                p.quad(31.68, 39.18, 28.39, 38.06)
                p.quad(27.27, 41.34, 25.08, 39.67)
                p.quad(18.53, 34.65, 23, 27)
                p.closeSubpath()
                p.start(23, 27)
                p.quad(24.58, 35.72, 16.72, 38.19)
                p.quad(14.09, 39.02, 14.15, 35.54)
                p.quad(10.68, 35.48, 11.59, 32.89)
                p.quad(14.33, 25.11, 23, 27)
                p.closeSubpath()
                p.start(23, 27)
                p.quad(15.19, 31.21, 10.41, 24.48)
                p.quad(8.81, 22.24, 12.14, 21.23)
                p.quad(11.13, 17.9, 13.88, 17.97)
                p.quad(22.12, 18.18, 23, 27)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.79) { p in
                p.start(23.21, 25.79)
                p.quad(20.22, 21.51, 23.71, 15.88)
                p.quad(24.5, 18.52, 27.34, 16.53)
                p.quad(27.49, 22.8, 23.21, 25.79)
                p.closeSubpath()
                p.start(24.22, 26.83)
                p.quad(27.36, 22.66, 33.79, 24.24)
                p.quad(31.53, 25.81, 34.31, 27.89)
                p.quad(28.38, 29.97, 24.22, 26.83)
                p.closeSubpath()
                p.start(23.54, 28.11)
                p.quad(28.48, 29.8, 28.96, 36.41)
                p.quad(26.77, 34.73, 25.64, 38.03)
                p.quad(21.84, 33.04, 23.54, 28.11)
                p.closeSubpath()
                p.start(22.11, 27.86)
                p.quad(22.03, 33.07, 15.89, 35.58)
                p.quad(16.81, 32.98, 13.32, 32.93)
                p.quad(16.9, 27.76, 22.11, 27.86)
                p.closeSubpath()
                p.start(21.92, 26.42)
                p.quad(16.92, 27.95, 12.65, 22.89)
                p.quad(15.39, 22.96, 14.38, 19.64)
                p.quad(20.38, 21.43, 21.92, 26.42)
                p.closeSubpath()
            },
            Layer(.sunbeam, .floating) { p in
                p.disc(23, 27, 2.46, 2.46)
            },
            Layer(.rim, .floating, alpha: 0.98) { p in
                p.start(34, 15)
                p.quad(30.8, 12.53, 32.71, 9.3)
                p.quad(33.35, 8.22, 34.39, 9.41)
                p.quad(35.59, 8.37, 36.07, 9.53)
                p.quad(37.51, 13, 34, 15)
                p.closeSubpath()
                p.start(34, 15)
                p.quad(35.36, 11.2, 39.03, 12.02)
                p.quad(40.25, 12.29, 39.43, 13.65)
                p.quad(40.79, 14.46, 39.84, 15.27)
                p.quad(36.99, 17.72, 34, 15)
                p.closeSubpath()
                p.start(34, 15)
                p.quad(38.04, 15.12, 38.39, 18.86)
                p.quad(38.51, 20.1, 36.97, 19.75)
                p.quad(36.61, 21.29, 35.54, 20.64)
                p.quad(32.34, 18.68, 34, 15)
                p.closeSubpath()
                p.start(34, 15)
                p.quad(35.13, 18.87, 31.69, 20.37)
                p.quad(30.54, 20.87, 30.4, 19.29)
                p.quad(28.82, 19.43, 29.12, 18.21)
                p.quad(29.98, 14.56, 34, 15)
                p.closeSubpath()
                p.start(34, 15)
                p.quad(30.66, 17.28, 28.18, 14.46)
                p.quad(27.35, 13.52, 28.81, 12.9)
                p.quad(28.19, 11.44, 29.44, 11.35)
                p.quad(33.18, 11.05, 34, 15)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.79) { p in
                p.start(34.04, 14.44)
                p.quad(32.48, 12.65, 33.79, 9.93)
                p.quad(34.27, 11.09, 35.47, 10.05)
                p.quad(35.83, 12.88, 34.04, 14.44)
                p.closeSubpath()
                p.start(34.54, 14.86)
                p.quad(35.77, 12.83, 38.75, 13.24)
                p.quad(37.8, 14.05, 39.16, 14.87)
                p.quad(36.58, 16.09, 34.54, 14.86)
                p.closeSubpath()
                p.start(34.3, 15.48)
                p.quad(36.61, 16.01, 37.15, 18.98)
                p.quad(36.07, 18.32, 35.72, 19.87)
                p.quad(33.76, 17.79, 34.3, 15.48)
                p.closeSubpath()
                p.start(33.64, 15.43)
                p.quad(33.85, 17.8, 31.19, 19.22)
                p.quad(31.48, 18, 29.9, 18.14)
                p.quad(31.27, 15.63, 33.64, 15.43)
                p.closeSubpath()
                p.start(33.48, 14.79)
                p.quad(31.29, 15.72, 29.12, 13.63)
                p.quad(30.36, 13.53, 29.75, 12.08)
                p.quad(32.55, 12.6, 33.48, 14.79)
                p.closeSubpath()
            },
            Layer(.sunbeam, .floating) { p in
                p.disc(34, 15, 1.12, 1.12)
            },
            Layer(.rim, .floating, alpha: 0.98) { p in
                p.start(177, 17)
                p.quad(168.94, 14.27, 170.53, 6.52)
                p.quad(171.06, 3.93, 173.95, 5.6)
                p.quad(175.61, 2.71, 177.37, 4.69)
                p.quad(182.62, 10.61, 177, 17)
                p.closeSubpath()
                p.start(177, 17)
                p.quad(177.1, 8.49, 184.97, 7.61)
                p.quad(187.59, 7.31, 186.9, 10.57)
                p.quad(190.16, 11.26, 188.83, 13.54)
                p.quad(184.82, 20.37, 177, 17)
                p.closeSubpath()
                p.start(177, 17)
                p.quad(185.13, 14.47, 188.39, 21.68)
                p.quad(189.49, 24.07, 186.17, 24.43)
                p.quad(186.52, 27.74, 183.94, 27.17)
                p.quad(176.22, 25.47, 177, 17)
                p.closeSubpath()
                p.start(177, 17)
                p.quad(181.91, 23.94, 176.08, 29.28)
                p.quad(174.12, 31.06, 172.77, 28.02)
                p.quad(169.72, 29.37, 169.47, 26.75)
                p.quad(168.69, 18.87, 177, 17)
                p.closeSubpath()
                p.start(177, 17)
                p.quad(171.91, 23.82, 165.03, 19.91)
                p.quad(162.74, 18.61, 165.22, 16.38)
                p.quad(162.99, 13.9, 165.41, 12.85)
                p.quad(172.66, 9.69, 177, 17)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.79) { p in
                p.start(176.69, 15.86)
                p.quad(172.36, 13.36, 173.11, 7.05)
                p.quad(174.86, 9.02, 176.53, 6.13)
                p.quad(179.2, 11.52, 176.69, 15.86)
                p.closeSubpath()
                p.start(177.99, 16.36)
                p.quad(179.03, 11.46, 185.26, 10.23)
                p.quad(183.93, 12.5, 187.19, 13.19)
                p.quad(182.89, 17.4, 177.99, 16.36)
                p.closeSubpath()
                p.start(177.92, 17.74)
                p.quad(182.9, 17.22, 186, 22.76)
                p.quad(183.41, 22.2, 183.77, 25.52)
                p.quad(178.44, 22.72, 177.92, 17.74)
                p.closeSubpath()
                p.start(176.57, 18.1)
                p.quad(178.62, 22.67, 174.3, 27.34)
                p.quad(174.04, 24.71, 170.99, 26.07)
                p.quad(172, 20.14, 176.57, 18.1)
                p.closeSubpath()
                p.start(175.82, 16.94)
                p.quad(172.1, 20.29, 166.33, 17.62)
                p.quad(168.75, 16.57, 166.52, 14.09)
                p.quad(172.47, 13.22, 175.82, 16.94)
                p.closeSubpath()
            },
            Layer(.sunbeam, .floating) { p in
                p.disc(177, 17, 2.36, 2.36)
            },
            Layer(.rim, .floating, alpha: 0.98) { p in
                p.start(189, 27)
                p.quad(186.39, 23.92, 188.93, 21.15)
                p.quad(189.78, 20.23, 190.54, 21.62)
                p.quad(191.93, 20.85, 192.16, 22.08)
                p.quad(192.85, 25.77, 189, 27)
                p.closeSubpath()
                p.start(189, 27)
                p.quad(191.12, 23.57, 194.54, 25.13)
                p.quad(195.67, 25.65, 194.6, 26.8)
                p.quad(195.76, 27.88, 194.66, 28.48)
                p.quad(191.36, 30.28, 189, 27)
                p.closeSubpath()
                p.start(189, 27)
                p.quad(192.93, 27.96, 192.49, 31.69)
                p.quad(192.35, 32.93, 190.92, 32.26)
                p.quad(190.25, 33.7, 189.34, 32.83)
                p.quad(186.61, 30.25, 189, 27)
                p.closeSubpath()
                p.start(189, 27)
                p.quad(189.3, 31.02, 185.62, 31.77)
                p.quad(184.39, 32.02, 184.59, 30.45)
                p.quad(183.02, 30.25, 183.55, 29.13)
                p.quad(185.16, 25.73, 189, 27)
                p.closeSubpath()
                p.start(189, 27)
                p.quad(185.26, 28.53, 183.42, 25.26)
                p.quad(182.8, 24.17, 184.36, 23.87)
                p.quad(184.06, 22.31, 185.3, 22.48)
                p.quad(189.02, 22.96, 189, 27)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.79) { p in
                p.start(189.15, 26.46)
                p.quad(188, 24.38, 189.85, 22)
                p.quad(190.08, 23.23, 191.47, 22.46)
                p.quad(191.23, 25.31, 189.15, 26.46)
                p.closeSubpath()
                p.start(189.56, 26.98)
                p.quad(191.18, 25.24, 194.02, 26.27)
                p.quad(192.92, 26.87, 194.08, 27.94)
                p.quad(191.3, 28.6, 189.56, 26.98)
                p.closeSubpath()
                p.start(189.19, 27.53)
                p.quad(191.35, 28.53, 191.25, 31.54)
                p.quad(190.34, 30.68, 189.67, 32.12)
                p.quad(188.19, 29.68, 189.19, 27.53)
                p.closeSubpath()
                p.start(188.56, 27.34)
                p.quad(188.27, 29.7, 185.37, 30.54)
                p.quad(185.91, 29.41, 184.34, 29.22)
                p.quad(186.2, 27.05, 188.56, 27.34)
                p.closeSubpath()
                p.start(188.54, 26.69)
                p.quad(186.2, 27.14, 184.51, 24.65)
                p.quad(185.75, 24.81, 185.45, 23.26)
                p.quad(188.08, 24.35, 188.54, 26.69)
                p.closeSubpath()
            },
            Layer(.sunbeam, .floating) { p in
                p.disc(189, 27, 1.12, 1.12)
            },
            Layer(.blush, .petalB, alpha: 0.98, pivot: CGPoint(x: 13, y: 13)) { p in
                p.start(15.11, 8.47)
                p.quad(17.11, 16.02, 11.79, 17.95)
                p.quad(7.2, 13.61, 15.11, 8.47)
                p.closeSubpath()
            },
            Layer(.blush, .petalA, alpha: 0.98, pivot: CGPoint(x: 158, y: 17)) { p in
                p.start(161.01, 13.01)
                p.quad(161.39, 20.81, 155.79, 21.59)
                p.quad(152.2, 16.39, 161.01, 13.01)
                p.closeSubpath()
            }
        ])

    // Thái Cực · yin_yang
    static let taiji = FrameArt("091B25", "224355", "94BCCA", "F7F5DF",
        ring: [
            Layer(.rim, width: 2, alpha: 0.84) { p in
                p.disc(0, 0, 52, 52)
            },
            Layer(.ivory, .noon, alpha: 0.97, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(0, -52)
                p.cubic(-50, -43, -77, 14, -29, 49)
                p.cubic(-80, 29, -66, -55, -4, -60)
                p.quad(11, -60, 6, -53)
                p.closeSubpath()
            },
            Layer(.jet, .noon, alpha: 0.99, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(0, 52)
                p.cubic(50, 43, 77, -14, 29, -49)
                p.cubic(80, -29, 66, 55, 4, 60)
                p.quad(-11, 60, -6, 53)
                p.closeSubpath()
            },
            Layer(.moonbeam, .noon, width: 0.9, alpha: 0.74, pivot: CGPoint(x: 0, y: 0)) { p in
                p.start(0, 52)
                p.cubic(50, 43, 77, -14, 29, -49)
                p.cubic(80, -29, 66, 55, 4, 60)
                p.quad(-11, 60, -6, 53)
                p.closeSubpath()
            },
            Layer(.noir, .noon, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(0, -56, 2, 2)
            },
            Layer(.white, .noon, pivot: CGPoint(x: 0, y: 0)) { p in
                p.disc(0, 56, 2, 2)
            },
            Layer(.nimbus, .flickerB, alpha: 0.62) { p in
                p.disc(0, 52, 22, 16)
            },
            Layer(.ivory, .backward, pivot: CGPoint(x: 0, y: 52)) { p in
                p.disc(0, 52, 12.6, 12.6)
            },
            Layer(.noir, .backward, pivot: CGPoint(x: 0, y: 52)) { p in
                p.start(0, 39.4)
                p.cubic(16.8, 39.4, 16.8, 64.6, 0, 64.6)
                p.cubic(8.4, 64.6, 8.4, 52, 0, 52)
                p.cubic(-8.4, 52, -8.4, 39.4, 0, 39.4)
                p.closeSubpath()
            },
            Layer(.white, .backward, pivot: CGPoint(x: 0, y: 52)) { p in
                p.disc(0, 45.7, 1.94, 1.94)
            },
            Layer(.noir, .backward, pivot: CGPoint(x: 0, y: 52)) { p in
                p.disc(0, 58.3, 1.94, 1.94)
            },
            Layer(.rim, width: 1, alpha: 0.95) { p in
                p.disc(0, 52, 12.6, 12.6)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(5, 22)
                p.quad(16, 5, 50, 8)
                p.line(148, 8)
                p.quad(180, 6, 195, 23)
                p.quad(178, 43, 149, 40)
                p.line(49, 40)
                p.quad(21, 43, 5, 22)
                p.closeSubpath()
            },
            Layer(.ivory, width: 1.15, alpha: 0.95) { p in
                p.start(5, 22)
                p.quad(16, 5, 50, 8)
                p.line(148, 8)
                p.quad(180, 6, 195, 23)
                p.quad(178, 43, 149, 40)
                p.line(49, 40)
                p.quad(21, 43, 5, 22)
                p.closeSubpath()
            },
            Layer(.nimbus, .flickerA, alpha: 0.8) { p in
                p.disc(25, 24, 25, 23)
            },
            Layer(.ivory, .backward, pivot: CGPoint(x: 22, y: 24)) { p in
                p.disc(22, 24, 13.56, 13.56)
            },
            Layer(.noir, .backward, pivot: CGPoint(x: 22, y: 24)) { p in
                p.start(22, 10.44)
                p.cubic(40.08, 10.44, 40.08, 37.56, 22, 37.56)
                p.cubic(31.04, 37.56, 31.04, 24, 22, 24)
                p.cubic(12.96, 24, 12.96, 10.44, 22, 10.44)
                p.closeSubpath()
            },
            Layer(.white, .backward, pivot: CGPoint(x: 22, y: 24)) { p in
                p.disc(22, 17.22, 2.09, 2.09)
            },
            Layer(.noir, .backward, pivot: CGPoint(x: 22, y: 24)) { p in
                p.disc(22, 30.78, 2.09, 2.09)
            },
            Layer(.rim, width: 1, alpha: 0.95) { p in
                p.disc(22, 24, 13.56, 13.56)
            },
            Layer(.ivory, alpha: 0.95) { p in
                p.start(140, 39)
                p.cubic(180, 34, 190, 27, 169, 13)
                p.quad(199, 15, 195, 26)
                p.quad(189, 41, 140, 39)
                p.closeSubpath()
            },
            Layer(.noir) { p in
                p.start(137, 10)
                p.cubic(172, 8, 190, 22, 166, 33)
                p.quad(185, 19, 137, 10)
                p.closeSubpath()
            },
            Layer(.noir) { p in
                p.disc(183, 31, 2.8, 2.8)
            },
            Layer(.light) { p in
                p.disc(171, 17, 2, 2)
            },
            Layer(.rim, .trailOfStars, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(16, 10)
                p.quad(102, 5, 161, 9)
                p.quad(190, 11, 194, 25)
            },
            Layer(.light, .trailOfStars, width: 1.1, alpha: 0.98) { p in
                p.start(16, 10)
                p.quad(102, 5, 161, 9)
                p.quad(190, 11, 194, 25)
            }
        ])

    // Ngọc Ấn · solid
    static let seal = FrameArt("0F2A26", "226859", "83CEAC", "E6FFE6",
        ring: [
            Layer(.base, width: 6, alpha: 0.93) { p in
                p.disc(0, 0, 52, 52)
            },
            Layer(.rim, width: 3.7, alpha: 0.95) { p in
                p.disc(0, 0, 53, 53)
            },
            Layer(.light, width: 1, alpha: 0.75) { p in
                p.disc(0, 0, 50.5, 50.5)
            },
            Layer(.rim, width: 2.75, alpha: 0.99) { p in
                p.start(-15, -52)
                p.line(-15, -57)
                p.line(-8, -57)
                p.line(-8, -62)
                p.line(8, -62)
                p.line(8, -57)
                p.line(15, -57)
                p.line(15, -52)
                p.start(52, -15)
                p.line(57, -15)
                p.line(57, -8)
                p.line(62, -8)
                p.line(62, 8)
                p.line(57, 8)
                p.line(57, 15)
                p.line(52, 15)
                p.start(15, 52)
                p.line(15, 57)
                p.line(8, 57)
                p.line(8, 62)
                p.line(-8, 62)
                p.line(-8, 57)
                p.line(-15, 57)
                p.line(-15, 52)
                p.start(-52, 15)
                p.line(-57, 15)
                p.line(-57, 8)
                p.line(-62, 8)
                p.line(-62, -8)
                p.line(-57, -8)
                p.line(-57, -15)
                p.line(-52, -15)
            },
            Layer(.light, width: 1.35, alpha: 0.9) { p in
                p.start(-10, -53)
                p.line(-4, -53)
                p.line(-4, -58)
                p.line(4, -58)
                p.line(4, -53)
                p.line(10, -53)
                p.start(53, -10)
                p.line(53, -4)
                p.line(58, -4)
                p.line(58, 4)
                p.line(53, 4)
                p.line(53, 10)
                p.start(10, 53)
                p.line(4, 53)
                p.line(4, 58)
                p.line(-4, 58)
                p.line(-4, 53)
                p.line(-10, 53)
                p.start(-53, 10)
                p.line(-53, 4)
                p.line(-58, 4)
                p.line(-58, -4)
                p.line(-53, -4)
                p.line(-53, -10)
            },
            Layer(.enamel) { p in
                p.start(-11, 44)
                p.line(9, 44)
                p.line(11, 47)
                p.line(11, 64)
                p.line(-10, 64)
                p.closeSubpath()
            },
            Layer(.light, width: 1.45, alpha: 0.97) { p in
                p.start(-10, 44)
                p.line(10, 44)
                p.line(10, 64)
                p.line(-10, 64)
                p.closeSubpath()
                p.start(-6, 60)
                p.line(-6, 48)
                p.line(-2, 48)
                p.line(-2, 60)
                p.line(6, 60)
                p.line(6, 56)
                p.line(2, 56)
                p.line(2, 48)
                p.line(6, 48)
                p.line(6, 52)
            },
            Layer(.rim, .shimmer, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(-53, 4)
                p.quad(-53, -49, -10, -53)
                p.line(-8, -61)
                p.line(8, -61)
                p.line(10, -53)
                p.quad(53, -49, 53, 4)
            },
            Layer(.light, .shimmer, width: 1.1, alpha: 0.98) { p in
                p.start(-53, 4)
                p.quad(-53, -49, -10, -53)
                p.line(-8, -61)
                p.line(8, -61)
                p.line(10, -53)
                p.quad(53, -49, 53, 4)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(5, 13)
                p.line(14, 13)
                p.line(14, 7)
                p.line(186, 7)
                p.line(186, 13)
                p.line(195, 13)
                p.line(195, 35)
                p.line(186, 35)
                p.line(186, 41)
                p.line(14, 41)
                p.line(14, 35)
                p.line(5, 35)
                p.closeSubpath()
            },
            Layer(.rim, width: 1.6, alpha: 0.95) { p in
                p.start(5, 13)
                p.line(14, 13)
                p.line(14, 7)
                p.line(186, 7)
                p.line(186, 13)
                p.line(195, 13)
                p.line(195, 35)
                p.line(186, 35)
                p.line(186, 41)
                p.line(14, 41)
                p.line(14, 35)
                p.line(5, 35)
                p.closeSubpath()
            },
            Layer(.light, width: 1, alpha: 0.65) { p in
                p.start(32, 11)
                p.line(49, 11)
                p.start(32, 37)
                p.line(49, 37)
                p.start(168, 11)
                p.line(151, 11)
                p.start(168, 37)
                p.line(151, 37)
            },
            Layer(.enamel) { p in
                p.start(9.66, 14.6)
                p.line(28.46, 14.6)
                p.line(30.34, 17.42)
                p.line(30.34, 33.4)
                p.line(10.6, 33.4)
                p.closeSubpath()
            },
            Layer(.light, width: 1.363, alpha: 0.97) { p in
                p.start(10.6, 14.6)
                p.line(29.4, 14.6)
                p.line(29.4, 33.4)
                p.line(10.6, 33.4)
                p.closeSubpath()
                p.start(14.36, 29.64)
                p.line(14.36, 18.36)
                p.line(18.12, 18.36)
                p.line(18.12, 29.64)
                p.line(25.64, 29.64)
                p.line(25.64, 25.88)
                p.line(21.88, 25.88)
                p.line(21.88, 18.36)
                p.line(25.64, 18.36)
                p.line(25.64, 22.12)
            },
            Layer(.enamel) { p in
                p.start(169.66, 14.6)
                p.line(188.46, 14.6)
                p.line(190.34, 17.42)
                p.line(190.34, 33.4)
                p.line(170.6, 33.4)
                p.closeSubpath()
            },
            Layer(.light, width: 1.363, alpha: 0.97) { p in
                p.start(170.6, 14.6)
                p.line(189.4, 14.6)
                p.line(189.4, 33.4)
                p.line(170.6, 33.4)
                p.closeSubpath()
                p.start(174.36, 29.64)
                p.line(174.36, 18.36)
                p.line(178.12, 18.36)
                p.line(178.12, 29.64)
                p.line(185.64, 29.64)
                p.line(185.64, 25.88)
                p.line(181.88, 25.88)
                p.line(181.88, 18.36)
                p.line(185.64, 18.36)
                p.line(185.64, 22.12)
            },
            Layer(.rim, .shimmer, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(14, 7)
                p.line(186, 7)
            },
            Layer(.light, .shimmer, width: 1.1, alpha: 0.98) { p in
                p.start(14, 7)
                p.line(186, 7)
            }
        ])

    // Vân Cẩm · gradient
    static let silkCloud = FrameArt("2D193E", "844071", "DCB3FC", "FFF3DC",
        ring: [
            Layer(.silk, width: 3.2, alpha: 0.97) { p in
                p.disc(0, 0, 52, 52)
            },
            Layer(.rim, width: 1, alpha: 0.69) { p in
                p.disc(0, 0, 55, 55)
            },
            Layer(.aura, .floating, alpha: 0.89) { p in
                p.start(-31.17, 39.37)
                p.quad(-42.35, 35.39, -51.68, 36.22)
                p.cubic(-68.03, 34.91, -66.27, 19.76, -58.04, 21.43)
                p.quad(-57.02, 16.9, -50.84, 18.66)
                p.quad(-41.69, 13.77, -36.79, 22.92)
                p.quad(-30.14, 25.88, -34.4, 30.96)
                p.quad(-37.91, 34.38, -40.96, 30.03)
                p.cubic(-38, 32.34, -33.75, 27.26, -38.74, 25.04)
                p.cubic(-43.35, 21.99, -48.63, 31.6, -31.17, 39.37)
                p.closeSubpath()
                p.start(-41.79, 38.62)
                p.quad(-55.1, 41.66, -63.6, 33.9)
                p.quad(-62.4, 42.4, -41.79, 38.62)
                p.closeSubpath()
                p.start(31.17, -39.37)
                p.quad(42.35, -35.39, 51.68, -36.22)
                p.cubic(68.03, -34.91, 66.27, -19.76, 58.04, -21.43)
                p.quad(57.02, -16.9, 50.84, -18.66)
                p.quad(41.69, -13.77, 36.79, -22.92)
                p.quad(30.14, -25.88, 34.4, -30.96)
                p.quad(37.91, -34.38, 40.96, -30.03)
                p.cubic(38, -32.34, 33.75, -27.26, 38.74, -25.04)
                p.cubic(43.35, -21.99, 48.63, -31.6, 31.17, -39.37)
                p.closeSubpath()
                p.start(41.79, -38.62)
                p.quad(55.1, -41.66, 63.6, -33.9)
                p.quad(62.4, -42.4, 41.79, -38.62)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.9) { p in
                p.start(-31.17, 39.37)
                p.quad(-42.35, 35.39, -51.68, 36.22)
                p.cubic(-68.03, 34.91, -66.27, 19.76, -58.04, 21.43)
                p.quad(-57.02, 16.9, -50.84, 18.66)
                p.quad(-41.69, 13.77, -36.79, 22.92)
                p.quad(-30.14, 25.88, -34.4, 30.96)
                p.quad(-37.91, 34.38, -40.96, 30.03)
                p.cubic(-38, 32.34, -33.75, 27.26, -38.74, 25.04)
                p.cubic(-43.35, 21.99, -48.63, 31.6, -31.17, 39.37)
                p.closeSubpath()
                p.start(-41.79, 38.62)
                p.quad(-55.1, 41.66, -63.6, 33.9)
                p.quad(-62.4, 42.4, -41.79, 38.62)
                p.closeSubpath()
                p.start(31.17, -39.37)
                p.quad(42.35, -35.39, 51.68, -36.22)
                p.cubic(68.03, -34.91, 66.27, -19.76, 58.04, -21.43)
                p.quad(57.02, -16.9, 50.84, -18.66)
                p.quad(41.69, -13.77, 36.79, -22.92)
                p.quad(30.14, -25.88, 34.4, -30.96)
                p.quad(37.91, -34.38, 40.96, -30.03)
                p.cubic(38, -32.34, 33.75, -27.26, 38.74, -25.04)
                p.cubic(43.35, -21.99, 48.63, -31.6, 31.17, -39.37)
                p.closeSubpath()
                p.start(41.79, -38.62)
                p.quad(55.1, -41.66, 63.6, -33.9)
                p.quad(62.4, -42.4, 41.79, -38.62)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 1, alpha: 0.91) { p in
                p.start(-49.73, 25.13)
                p.quad(-45.2, 26.15, -49.55, 29.19)
                p.cubic(-55.1, 32.7, -59.62, 22.72, -50.37, 19.86)
                p.start(-48.91, 34.46)
                p.quad(-59.9, 34.55, -62.21, 28.54)
                p.start(49.73, -25.13)
                p.quad(45.2, -26.15, 49.55, -29.19)
                p.cubic(55.1, -32.7, 59.62, -22.72, 50.37, -19.86)
                p.start(48.91, -34.46)
                p.quad(59.9, -34.55, 62.21, -28.54)
            },
            Layer(.silk) { p in
                p.start(-8, 52)
                p.quad(-27, 55, -38, 44)
                p.quad(-26, 59, -8, 56)
                p.quad(-5, 60, -22, 61)
                p.quad(-11, 65, 3, 55)
                p.closeSubpath()
                p.start(8, -52)
                p.quad(27, -55, 38, -44)
                p.quad(26, -59, 8, -56)
                p.quad(5, -60, 22, -61)
                p.quad(11, -65, -3, -55)
                p.closeSubpath()
            },
            Layer(.rim, .shimmer, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(-51, 12)
                p.quad(-62, -31, -20, -48)
                p.quad(12, -60, 36, -39)
            },
            Layer(.light, .shimmer, width: 1.1, alpha: 0.98) { p in
                p.start(-51, 12)
                p.quad(-62, -31, -20, -48)
                p.quad(12, -60, 36, -39)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(6, 27)
                p.cubic(1, 10, 29, 7, 52, 8)
                p.cubic(108, 12, 142, 5, 167, 7)
                p.quad(193, 8, 195, 23)
                p.cubic(199, 40, 165, 39, 126, 39)
                p.quad(60, 43, 26, 40)
                p.quad(13, 39, 6, 27)
                p.closeSubpath()
            },
            Layer(.silk, width: 1.15, alpha: 0.95) { p in
                p.start(6, 27)
                p.cubic(1, 10, 29, 7, 52, 8)
                p.cubic(108, 12, 142, 5, 167, 7)
                p.quad(193, 8, 195, 23)
                p.cubic(199, 40, 165, 39, 126, 39)
                p.quad(60, 43, 26, 40)
                p.quad(13, 39, 6, 27)
                p.closeSubpath()
            },
            Layer(.aura, alpha: 0.97) { p in
                p.start(39.95, 28.1)
                p.quad(27.44, 27.75, 18.35, 31.62)
                p.cubic(1.52, 35.64, -1.65, 19.87, 7.14, 18.86)
                p.quad(6.69, 13.99, 13.47, 13.73)
                p.quad(21.06, 5.84, 28.95, 13.43)
                p.quad(36.59, 14.23, 33.97, 20.71)
                p.quad(31.56, 25.29, 27.09, 21.92)
                p.cubic(30.81, 23.28, 33.42, 16.8, 27.69, 16.19)
                p.cubic(22.06, 14.64, 19.91, 25.99, 39.95, 28.1)
                p.closeSubpath()
                p.start(29.05, 30.82)
                p.quad(16.69, 38.2, 5.64, 33.18)
                p.quad(9.61, 41.32, 29.05, 30.82)
                p.closeSubpath()
                p.start(160.05, 28.1)
                p.quad(172.56, 27.75, 181.65, 31.62)
                p.cubic(198.48, 35.64, 201.65, 19.87, 192.86, 18.86)
                p.quad(193.31, 13.99, 186.53, 13.73)
                p.quad(178.94, 5.84, 171.05, 13.43)
                p.quad(163.41, 14.23, 166.03, 20.71)
                p.quad(168.44, 25.29, 172.91, 21.92)
                p.cubic(169.19, 23.28, 166.58, 16.8, 172.31, 16.19)
                p.cubic(177.94, 14.64, 180.09, 25.99, 160.05, 28.1)
                p.closeSubpath()
                p.start(170.95, 30.82)
                p.quad(183.31, 38.2, 194.36, 33.18)
                p.quad(190.39, 41.32, 170.95, 30.82)
                p.closeSubpath()
            },
            Layer(.light, width: 0.9, alpha: 0.9) { p in
                p.start(39.95, 28.1)
                p.quad(27.44, 27.75, 18.35, 31.62)
                p.cubic(1.52, 35.64, -1.65, 19.87, 7.14, 18.86)
                p.quad(6.69, 13.99, 13.47, 13.73)
                p.quad(21.06, 5.84, 28.95, 13.43)
                p.quad(36.59, 14.23, 33.97, 20.71)
                p.quad(31.56, 25.29, 27.09, 21.92)
                p.cubic(30.81, 23.28, 33.42, 16.8, 27.69, 16.19)
                p.cubic(22.06, 14.64, 19.91, 25.99, 39.95, 28.1)
                p.closeSubpath()
                p.start(29.05, 30.82)
                p.quad(16.69, 38.2, 5.64, 33.18)
                p.quad(9.61, 41.32, 29.05, 30.82)
                p.closeSubpath()
                p.start(160.05, 28.1)
                p.quad(172.56, 27.75, 181.65, 31.62)
                p.cubic(198.48, 35.64, 201.65, 19.87, 192.86, 18.86)
                p.quad(193.31, 13.99, 186.53, 13.73)
                p.quad(178.94, 5.84, 171.05, 13.43)
                p.quad(163.41, 14.23, 166.03, 20.71)
                p.quad(168.44, 25.29, 172.91, 21.92)
                p.cubic(169.19, 23.28, 166.58, 16.8, 172.31, 16.19)
                p.cubic(177.94, 14.64, 180.09, 25.99, 160.05, 28.1)
                p.closeSubpath()
                p.start(170.95, 30.82)
                p.quad(183.31, 38.2, 194.36, 33.18)
                p.quad(190.39, 41.32, 170.95, 30.82)
                p.closeSubpath()
            },
            Layer(.light, width: 1.1, alpha: 0.91) { p in
                p.start(16.69, 19.86)
                p.quad(21.56, 19.41, 18.2, 23.88)
                p.cubic(13.78, 29.21, 5.99, 20.67, 14.33, 14.79)
                p.start(20.56, 28.96)
                p.quad(9.55, 32.63, 5.28, 27.35)
                p.start(183.31, 19.86)
                p.quad(178.44, 19.41, 181.8, 23.88)
                p.cubic(186.22, 29.21, 194.01, 20.67, 185.67, 14.79)
                p.start(179.44, 28.96)
                p.quad(190.45, 32.63, 194.72, 27.35)
            },
            Layer(.silk) { p in
                p.start(11, 35)
                p.quad(32, 41, 63, 36)
                p.quad(42, 43, 9, 42)
                p.quad(23, 40, 11, 35)
                p.closeSubpath()
                p.start(189, 35)
                p.quad(168, 41, 137, 36)
                p.quad(158, 43, 191, 42)
                p.quad(177, 40, 189, 35)
                p.closeSubpath()
            },
            Layer(.rim, .shimmer, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(12, 14)
                p.quad(20, 6, 68, 9)
                p.cubic(108, 12, 142, 5, 167, 7)
                p.quad(191, 9, 195, 23)
            },
            Layer(.light, .shimmer, width: 1.1, alpha: 0.98) { p in
                p.start(12, 14)
                p.quad(20, 6, 68, 9)
                p.cubic(108, 12, 142, 5, 167, 7)
                p.quad(191, 9, 195, 23)
            }
        ])

    // Thanh Liên · fallback
    static let lotus = FrameArt("0C2332", "17606A", "72E3BE", "F2FFDD",
        ring: [
            Layer(.silk, width: 2.25, alpha: 0.84) { p in
                p.disc(0, 0, 52, 52)
            },
            Layer(.rim, width: 0.8, alpha: 0.65) { p in
                p.disc(0, 0, 55, 55)
            },
            Layer(.aura, .glyph, alpha: 0.74) { p in
                p.start(-8, 57)
                p.quad(-53, 57, -62, 7)
                p.quad(-43, 21, -43, 36)
                p.quad(-31, 33, -8, 57)
                p.closeSubpath()
                p.start(8, 57)
                p.quad(53, 57, 62, 7)
                p.quad(43, 21, 43, 36)
                p.quad(31, 33, 8, 57)
                p.closeSubpath()
            },
            Layer(.light, width: 1, alpha: 0.8) { p in
                p.start(-8, 57)
                p.quad(-42, 53, -57, 19)
                p.start(-17, 58)
                p.quad(-27, 60, -45, 50)
                p.start(8, 57)
                p.quad(42, 53, 57, 19)
                p.start(17, 58)
                p.quad(27, 60, 45, 50)
            },
            Layer(.nimbus, .floating, alpha: 0.82) { p in
                p.disc(0, 52, 30, 16)
            },
            Layer(.rim, .floating, alpha: 0.8) { p in
                p.start(0, 62)
                p.quad(5.86, 45.62, 27.63, 54.6)
                p.quad(13.26, 73.25, 0, 62)
                p.closeSubpath()
                p.start(0, 62)
                p.quad(-13.26, 73.25, -27.63, 54.6)
                p.quad(-5.86, 45.62, 0, 62)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(0, 62)
                p.quad(5.86, 45.62, 27.63, 54.6)
                p.quad(13.26, 73.25, 0, 62)
                p.closeSubpath()
                p.start(0, 62)
                p.quad(-13.26, 73.25, -27.63, 54.6)
                p.quad(-5.86, 45.62, 0, 62)
                p.closeSubpath()
            },
            Layer(.aura, .floating, alpha: 0.8) { p in
                p.start(0, 62)
                p.quad(-2.81, 44.84, 20.57, 42.13)
                p.quad(17.06, 65.41, 0, 62)
                p.closeSubpath()
                p.start(0, 62)
                p.quad(-17.06, 65.41, -20.57, 42.13)
                p.quad(2.81, 44.84, 0, 62)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(0, 62)
                p.quad(-2.81, 44.84, 20.57, 42.13)
                p.quad(17.06, 65.41, 0, 62)
                p.closeSubpath()
                p.start(0, 62)
                p.quad(-17.06, 65.41, -20.57, 42.13)
                p.quad(2.81, 44.84, 0, 62)
                p.closeSubpath()
            },
            Layer(.aura, .floating, alpha: 0.8) { p in
                p.start(0, 62)
                p.quad(-9.55, 47.46, 10.71, 35.48)
                p.quad(16.97, 58.18, 0, 62)
                p.closeSubpath()
                p.start(0, 62)
                p.quad(-16.97, 58.18, -10.71, 35.48)
                p.quad(9.55, 47.46, 0, 62)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(0, 62)
                p.quad(-9.55, 47.46, 10.71, 35.48)
                p.quad(16.97, 58.18, 0, 62)
                p.closeSubpath()
                p.start(0, 62)
                p.quad(-16.97, 58.18, -10.71, 35.48)
                p.quad(9.55, 47.46, 0, 62)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.96) { p in
                p.start(0, 62)
                p.quad(-14.3, 52.1, 0, 33.4)
                p.quad(14.3, 52.1, 0, 62)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(0, 62)
                p.quad(-14.3, 52.1, 0, 33.4)
                p.quad(14.3, 52.1, 0, 62)
                p.closeSubpath()
            },
            Layer(.rim, .floating, alpha: 0.72) { p in
                p.start(0, 58.7)
                p.quad(-4.4, 51, 0, 41.1)
                p.quad(4.4, 51, 0, 58.7)
                p.closeSubpath()
            },
            Layer(.rim, .lightOne, alpha: 0.28) { p in
                p.twinkle(0, -52, 10.2)
            },
            Layer(.light, .lightOne, alpha: 0.99) { p in
                p.twinkle(0, -52, 6)
            }
        ],
        tag: [
            Layer(.ink, alpha: 0.99) { p in
                p.start(6, 27)
                p.quad(20, 1, 60, 8)
                p.quad(100, 12, 140, 8)
                p.quad(180, 1, 194, 27)
                p.quad(182, 42, 139, 40)
                p.quad(100, 37, 61, 40)
                p.quad(18, 42, 6, 27)
                p.closeSubpath()
            },
            Layer(.silk, width: 1.15, alpha: 0.95) { p in
                p.start(6, 27)
                p.quad(20, 1, 60, 8)
                p.quad(100, 12, 140, 8)
                p.quad(180, 1, 194, 27)
                p.quad(182, 42, 139, 40)
                p.quad(100, 37, 61, 40)
                p.quad(18, 42, 6, 27)
                p.closeSubpath()
            },
            Layer(.rim, .floating, alpha: 0.8) { p in
                p.start(21, 34)
                p.quad(24.78, 23.43, 38.83, 29.22)
                p.quad(29.56, 41.26, 21, 34)
                p.closeSubpath()
                p.start(21, 34)
                p.quad(12.44, 41.26, 3.17, 29.22)
                p.quad(17.22, 23.43, 21, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(21, 34)
                p.quad(24.78, 23.43, 38.83, 29.22)
                p.quad(29.56, 41.26, 21, 34)
                p.closeSubpath()
                p.start(21, 34)
                p.quad(12.44, 41.26, 3.17, 29.22)
                p.quad(17.22, 23.43, 21, 34)
                p.closeSubpath()
            },
            Layer(.aura, .floating, alpha: 0.8) { p in
                p.start(21, 34)
                p.quad(19.18, 22.92, 34.28, 21.18)
                p.quad(32.01, 36.2, 21, 34)
                p.closeSubpath()
                p.start(21, 34)
                p.quad(9.99, 36.2, 7.72, 21.18)
                p.quad(22.82, 22.92, 21, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(21, 34)
                p.quad(19.18, 22.92, 34.28, 21.18)
                p.quad(32.01, 36.2, 21, 34)
                p.closeSubpath()
                p.start(21, 34)
                p.quad(9.99, 36.2, 7.72, 21.18)
                p.quad(22.82, 22.92, 21, 34)
                p.closeSubpath()
            },
            Layer(.aura, .floating, alpha: 0.8) { p in
                p.start(21, 34)
                p.quad(14.84, 24.62, 27.92, 16.88)
                p.quad(31.95, 31.53, 21, 34)
                p.closeSubpath()
                p.start(21, 34)
                p.quad(10.05, 31.53, 14.08, 16.88)
                p.quad(27.16, 24.62, 21, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(21, 34)
                p.quad(14.84, 24.62, 27.92, 16.88)
                p.quad(31.95, 31.53, 21, 34)
                p.closeSubpath()
                p.start(21, 34)
                p.quad(10.05, 31.53, 14.08, 16.88)
                p.quad(27.16, 24.62, 21, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.96) { p in
                p.start(21, 34)
                p.quad(11.77, 27.61, 21, 15.54)
                p.quad(30.23, 27.61, 21, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(21, 34)
                p.quad(11.77, 27.61, 21, 15.54)
                p.quad(30.23, 27.61, 21, 34)
                p.closeSubpath()
            },
            Layer(.rim, .floating, alpha: 0.72) { p in
                p.start(21, 31.87)
                p.quad(18.16, 26.9, 21, 20.51)
                p.quad(23.84, 26.9, 21, 31.87)
                p.closeSubpath()
            },
            Layer(.rim, .floating, alpha: 0.8) { p in
                p.start(179, 34)
                p.quad(182.78, 23.43, 196.83, 29.22)
                p.quad(187.56, 41.26, 179, 34)
                p.closeSubpath()
                p.start(179, 34)
                p.quad(170.44, 41.26, 161.17, 29.22)
                p.quad(175.22, 23.43, 179, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(179, 34)
                p.quad(182.78, 23.43, 196.83, 29.22)
                p.quad(187.56, 41.26, 179, 34)
                p.closeSubpath()
                p.start(179, 34)
                p.quad(170.44, 41.26, 161.17, 29.22)
                p.quad(175.22, 23.43, 179, 34)
                p.closeSubpath()
            },
            Layer(.aura, .floating, alpha: 0.8) { p in
                p.start(179, 34)
                p.quad(177.18, 22.92, 192.28, 21.18)
                p.quad(190.01, 36.2, 179, 34)
                p.closeSubpath()
                p.start(179, 34)
                p.quad(167.99, 36.2, 165.72, 21.18)
                p.quad(180.82, 22.92, 179, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(179, 34)
                p.quad(177.18, 22.92, 192.28, 21.18)
                p.quad(190.01, 36.2, 179, 34)
                p.closeSubpath()
                p.start(179, 34)
                p.quad(167.99, 36.2, 165.72, 21.18)
                p.quad(180.82, 22.92, 179, 34)
                p.closeSubpath()
            },
            Layer(.aura, .floating, alpha: 0.8) { p in
                p.start(179, 34)
                p.quad(172.84, 24.62, 185.92, 16.88)
                p.quad(189.95, 31.53, 179, 34)
                p.closeSubpath()
                p.start(179, 34)
                p.quad(168.05, 31.53, 172.08, 16.88)
                p.quad(185.16, 24.62, 179, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(179, 34)
                p.quad(172.84, 24.62, 185.92, 16.88)
                p.quad(189.95, 31.53, 179, 34)
                p.closeSubpath()
                p.start(179, 34)
                p.quad(168.05, 31.53, 172.08, 16.88)
                p.quad(185.16, 24.62, 179, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, alpha: 0.96) { p in
                p.start(179, 34)
                p.quad(169.77, 27.61, 179, 15.54)
                p.quad(188.23, 27.61, 179, 34)
                p.closeSubpath()
            },
            Layer(.light, .floating, width: 0.75, alpha: 0.93) { p in
                p.start(179, 34)
                p.quad(169.77, 27.61, 179, 15.54)
                p.quad(188.23, 27.61, 179, 34)
                p.closeSubpath()
            },
            Layer(.rim, .floating, alpha: 0.72) { p in
                p.start(179, 31.87)
                p.quad(176.16, 26.9, 179, 20.51)
                p.quad(181.84, 26.9, 179, 31.87)
                p.closeSubpath()
            },
            Layer(.rim, .shimmer, width: 3.3000000000000003, alpha: 0.21) { p in
                p.start(15, 15)
                p.quad(41, 1, 70, 9)
                p.quad(110, 12, 136, 8)
                p.quad(166, 4, 186, 16)
            },
            Layer(.light, .shimmer, width: 1.1, alpha: 0.98) { p in
                p.start(15, 15)
                p.quad(41, 1, 70, 9)
                p.quad(110, 12, 136, 8)
                p.quad(166, 4, 186, 16)
            }
        ])
}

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
    @State private var isVisible: Bool = false

    private static let anonymousAvatarImage: UIImage? = UIImage(named: "AnonymousAvatar")
    private static let avatarPalette: [(Color, Color)] = [
        (Color(red: 0.14, green: 0.56, blue: 0.45), Color(red: 0.07, green: 0.34, blue: 0.27)),
        (Color(red: 0.22, green: 0.64, blue: 0.84), Color(red: 0.13, green: 0.39, blue: 0.68)),
        (Color(red: 0.88, green: 0.49, blue: 0.26), Color(red: 0.70, green: 0.24, blue: 0.30)),
        (Color(red: 0.49, green: 0.40, blue: 0.86), Color(red: 0.30, green: 0.21, blue: 0.66)),
        (Color(red: 0.80, green: 0.36, blue: 0.52), Color(red: 0.54, green: 0.20, blue: 0.44)),
    ]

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
        let hash = abs(username.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        let pair = Self.avatarPalette[hash % Self.avatarPalette.count]
        return LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var initialText: String {
        let trimmed = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }

    var body: some View {
        let animActive = isAnimationActive
        let hasWings = frame.map { Regalia($0) == .crown && !$0.hasImage } ?? false
        let outerLayoutSize: CGFloat = {
            guard frame != nil else { return size + 10 }
            return max(size + 14, size * 1.36)
        }()

        ZStack {
            // Quầng linh khí phía sau khung: gradient tĩnh, chỉ animate opacity + scaleEffect trên GPU
            if showAuraHalo, let frame {
                let baseOpacity = colorScheme == .dark ? 0.20 : 0.12
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                primaryColor.opacity(baseOpacity),
                                secondaryColor.opacity(baseOpacity * 0.48),
                                .clear
                            ],
                            center: .center,
                            startRadius: size * 0.30,
                            endRadius: size * 0.78
                        )
                    )
                    .frame(width: size + 22, height: size + 22)
                    .modifier(GPUPulseAuraModifier(
                        isAnimatedFrame: frame.isAnimated,
                        active: animActive && Regalia(frame).usesServerPalette,
                        duration: 1.9,
                        lowOpacity: 0.50,
                        highOpacity: 1.0,
                        idleOpacity: 0.58,
                        lowScale: 0.96,
                        highScale: 1.06
                    ))
                    .allowsHitTesting(false)
            }

            // Avatar tròn bên trong (ưu tiên ẩn danh -> ảnh cục bộ của chính bạn -> ảnh từ server có cache -> chữ cái đầu)
            if isAnonymous {
                if let anonUIImage = Self.anonymousAvatarImage {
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
                frameOverlay(for: frame, animActive: animActive)
            } else {
                Circle()
                    .strokeBorder(TotoroxTheme.cardBorderColor, lineWidth: 1)
                    .frame(width: size + 2, height: size + 2)
            }
        }
        .frame(width: hasWings ? size * 1.96 : outerLayoutSize, height: outerLayoutSize)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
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
    private func frameOverlay(for frame: TitleFrameInfo, animActive: Bool) -> some View {
        ZStack {
            if frame.hasImage,
               let url = APIService.shared.titleFrameImageURL(relativePath: frame.imageUrl) {
                CachedRemoteFrameImage(url: url, size: size + 12) {
                    presetRing(for: frame, animActive: animActive)
                }
            } else {
                presetRing(for: frame, animActive: animActive)
            }

            // Ảnh tải từ máy chủ và khung không có họa tiết riêng vẫn hỗ trợ huy hiệu.
            if !frame.badgeIcon.isEmpty && (Regalia(frame).isAdditional || (frame.hasImage && !frame.isAnimated)) {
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
    private func presetRing(for frame: TitleFrameInfo, animActive: Bool) -> some View {
        let kind = Regalia(frame)
        let canAnimate = animate && frame.isAnimated && !reduceMotion
        OrnamentDrawing(kind: kind, isTag: false, animated: canAnimate, running: animActive, frame: frame)
            .frame(width: size * (kind == .crown ? 1.96 : 1.36), height: size * 1.36)
    }
}

// Reserve room for motifs on both ends even with a longer name from Admin.
private struct OrnamentTitleLayout: Layout {
    let compact: Bool
    let scale: CGFloat
    let elevated: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(.unspecified).width ?? 0
        let width = max((compact ? 108 : 145) * scale, (ideal + 4) / 0.59)
        return CGSize(width: min(proposal.width ?? width, width), height: (compact ? 28 : 38) * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY - (elevated ? bounds.height * 0.04 : 0))
        let room = ProposedViewSize(width: bounds.width * 0.59, height: bounds.height * 0.59)
        subviews.first?.place(at: center, anchor: .center, proposal: room)
    }
}

struct TitleBadgePillView: View {
    @ScaledMetric(relativeTo: .caption) private var titleScale: CGFloat = 1
    let frame: TitleFrameInfo
    var compact: Bool = true
    var animate: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.totoroxEffectsVisible) private var effectsVisible
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible: Bool = false

    private var isAnimationActive: Bool {
        animate && effectsVisible && isVisible && scenePhase == .active && frame.isAnimated && !reduceMotion
    }

    var body: some View {
        Group {
            let kind = Regalia(frame)
            if kind == .crown {
                let scale = min(1.4, max(1, titleScale))
                let canAnimate = animate && frame.isAnimated && !reduceMotion
                CrownTitleLayout(compact: compact, scale: scale) {
                    Text(frame.name)
                        .font(.system(size: (compact ? 11 : 14) * scale, weight: .bold))
                        .foregroundStyle(Regalia.crown.artwork.light)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
                }
                .background {
                    OrnamentDrawing(kind: .crown, isTag: true, animated: canAnimate, running: isAnimationActive, frame: frame)
                }
            } else if kind.isAdditional {
                let scale = min(1.4, max(1, titleScale))
                let canAnimate = animate && frame.isAnimated && !reduceMotion
                let ink = kind.usesServerPalette ? Color(hexString: frame.textColor, fallback: .white) : Color.white
                OrnamentTitleLayout(compact: compact, scale: scale, elevated: kind == .heart) {
                    HStack(spacing: 3) {
                        if !frame.badgeIcon.isEmpty {
                            Image(systemName: frame.badgeIcon)
                                .font(.system(size: (compact ? 9 : 12) * scale, weight: .semibold))
                        }
                        Text(frame.regaliaTitle)
                            .font(.system(size: (compact ? 11 : 14) * scale, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(ink)
                }
                .background {
                    OrnamentDrawing(kind: kind, isTag: true, animated: canAnimate, running: isAnimationActive, frame: frame)
                }
            } else {
                let scale = min(1.4, max(1, titleScale))
                let canAnimate = animate && frame.isAnimated && !reduceMotion
                let baseline: CGFloat = kind == .sword ? -1 : 0
                Text(frame.name)
                    .font(.system(size: (compact ? 11 : 14) * scale, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
                    .padding(.horizontal, compact ? 4 : 6)
                    .frame(minWidth: compact ? 60 : 78)
                    .padding(.horizontal, compact ? 19 : 25)
                    .offset(y: baseline * (compact ? 2 : 3) * scale)
                    .frame(height: (compact ? 29 : 39) * scale)
                    .background {
                        OrnamentDrawing(kind: kind, isTag: true, animated: canAnimate, running: isAnimationActive, frame: frame)
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(frame.regaliaTitle))
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
    }
}

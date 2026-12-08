import SwiftUI
import UIKit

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

/// Avatar người dùng kèm Khung Danh Hiệu (hỗ trợ cả hiệu ứng code tĩnh/động lẫn ảnh PNG upload từ Admin).
struct TitleAvatarFrameView: View {
    let username: String
    let frame: TitleFrameInfo?
    var size: CGFloat = 48
    var showAuraHalo: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var spinDegrees: Double = 0
    @State private var pulseActive: Bool = false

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

            // Avatar tròn bên trong với viền trong tinh tế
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
            guard frame?.isAnimated == true, !reduceMotion else { return }
            withAnimation(.linear(duration: 4.2).repeatForever(autoreverses: false)) {
                spinDegrees = 360
            }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                pulseActive = true
            }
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
                        lineWidth: pulseActive ? 3.3 : 2.3
                    )
                    .frame(width: ringSize, height: ringSize)
                    .shadow(color: primaryColor.opacity(pulseActive ? 0.78 : 0.30), radius: pulseActive ? 7 : 3)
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
                    .shadow(color: secondaryColor.opacity(pulseActive ? 0.65 : 0.32), radius: pulseActive ? 6 : 3)

                // Hạt linh khí xoay quanh vòng khung cho cảm giác tu tiên
                if !reduceMotion {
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
                if frame.isAnimated && !reduceMotion {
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
            guard frame.isAnimated, !reduceMotion else { return }
            withAnimation(.linear(duration: 2.6).repeatForever(autoreverses: false)) {
                shimmerPhase = 1.35
            }
        }
    }
}

/// Ô trưng bày danh hiệu tu tiên (nền tối sâu + hào quang + crest) cho thẻ ngang ở tab Linh Khung.
struct TitleShowcaseBannerView: View {
    let username: String
    let frame: TitleFrameInfo
    var isUnlocked: Bool = true
    var width: CGFloat = 108
    var height: CGFloat = 82

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glowShift: Bool = false

    private var primaryColor: Color {
        XianxiaPalette.primaryColor(for: frame)
    }

    private var secondaryColor: Color {
        XianxiaPalette.secondaryColor(for: frame)
    }

    var body: some View {
        ZStack {
            // Nền huyền ngọc tối để mọi hiệu ứng lửa / kim quang / cực quang nổi bật rõ nét
            LinearGradient(
                colors: [
                    XianxiaPalette.showcaseStageDark,
                    XianxiaPalette.showcaseStageDeep
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Hào quang linh khí lan tỏa theo màu từng danh hiệu
            RadialGradient(
                colors: [
                    primaryColor.opacity(isUnlocked ? (glowShift ? 0.48 : 0.30) : 0.18),
                    secondaryColor.opacity(isUnlocked ? 0.18 : 0.08),
                    .clear
                ],
                center: glowShift ? .topLeading : .center,
                startRadius: 4,
                endRadius: width * 0.75
            )

            // Vệt sáng đường chân trời tinh tế
            LinearGradient(
                colors: [
                    .clear,
                    secondaryColor.opacity(isUnlocked ? 0.24 : 0.08),
                    .clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1.2)
            .offset(y: height * 0.24)

            // Khung avatar + tên danh hiệu ánh sáng ở giữa
            VStack(spacing: 4) {
                TitleAvatarFrameView(
                    username: username,
                    frame: frame,
                    size: 38,
                    showAuraHalo: isUnlocked
                )
                .scaleEffect(0.92)

                Text(frame.name)
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, secondaryColor.opacity(0.95)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .shadow(color: primaryColor.opacity(0.85), radius: 4, x: 0, y: 0)
                    .padding(.horizontal, 6)
            }
            .opacity(isUnlocked ? 1.0 : 0.62)

            // Dấu góc cổ phong mảnh 4 phía
            cornerOrnaments
                .stroke(
                    primaryColor.opacity(isUnlocked ? 0.55 : 0.25),
                    lineWidth: 1.0
                )
                .padding(5)

            if !isUnlocked {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(4.5)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                    Spacer()
                }
                .padding(6)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            primaryColor.opacity(isUnlocked ? 0.65 : 0.22),
                            secondaryColor.opacity(isUnlocked ? 0.35 : 0.12)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .onAppear {
            guard frame.isAnimated, isUnlocked, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                glowShift = true
            }
        }
    }

    private var cornerOrnaments: Path {
        Path { path in
            let w = width - 10
            let h = height - 10
            let len: CGFloat = 7
            // Top-left
            path.move(to: CGPoint(x: 0, y: len))
            path.addLine(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: len, y: 0))
            // Top-right
            path.move(to: CGPoint(x: w - len, y: 0))
            path.addLine(to: CGPoint(x: w, y: 0))
            path.addLine(to: CGPoint(x: w, y: len))
            // Bottom-left
            path.move(to: CGPoint(x: 0, y: h - len))
            path.addLine(to: CGPoint(x: 0, y: h))
            path.addLine(to: CGPoint(x: len, y: h))
            // Bottom-right
            path.move(to: CGPoint(x: w - len, y: h))
            path.addLine(to: CGPoint(x: w, y: h))
            path.addLine(to: CGPoint(x: w, y: h - len))
        }
    }
}
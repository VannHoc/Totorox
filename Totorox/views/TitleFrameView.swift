import SwiftUI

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

/// Avatar người dùng kèm Khung Danh Hiệu (hỗ trợ cả hiệu ứng code tĩnh/động lẫn ảnh PNG upload từ Admin).
struct TitleAvatarFrameView: View {
    let username: String
    let frame: TitleFrameInfo?
    var size: CGFloat = 48

    @State private var spinDegrees: Double = 0
    @State private var pulseActive: Bool = false

    private var primaryColor: Color {
        frame.map { Color(hexString: $0.primaryColor, fallback: TotoroxTheme.mintAccent) }
            ?? TotoroxTheme.mintAccent
    }

    private var secondaryColor: Color {
        frame.map { Color(hexString: $0.secondaryColor, fallback: primaryColor) }
            ?? primaryColor.opacity(0.6)
    }

    private var avatarGradient: LinearGradient {
        let palette: [(Color, Color)] = [
            (Color(red: 0.25, green: 0.68, blue: 0.90), Color(red: 0.16, green: 0.45, blue: 0.78)),
            (Color(red: 0.24, green: 0.76, blue: 0.56), Color(red: 0.10, green: 0.50, blue: 0.38)),
            (Color(red: 0.94, green: 0.53, blue: 0.28), Color(red: 0.80, green: 0.25, blue: 0.34)),
            (Color(red: 0.54, green: 0.44, blue: 0.92), Color(red: 0.36, green: 0.24, blue: 0.74)),
            (Color(red: 0.88, green: 0.38, blue: 0.56), Color(red: 0.62, green: 0.22, blue: 0.52)),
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
            // Avatar tròn bên trong
            Circle()
                .fill(avatarGradient)
                .frame(width: size, height: size)
                .overlay {
                    Text(initialText)
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.white)
                }

            if let frame {
                frameOverlay(for: frame)
            }
        }
        .frame(width: size + 10, height: size + 10)
        .onAppear {
            guard frame?.isAnimated == true else { return }
            withAnimation(.linear(duration: 3.5).repeatForever(autoreverses: false)) {
                spinDegrees = 360
            }
            withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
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
                ZStack {
                    Circle()
                        .fill(primaryColor)
                        .frame(width: max(16, size * 0.38), height: max(16, size * 0.38))
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white, lineWidth: 1.4)
                        )
                    Image(systemName: frame.badgeIcon)
                        .font(.system(size: max(8.5, size * 0.2), weight: .bold))
                        .foregroundStyle(Color(hexString: frame.textColor, fallback: .white))
                }
                .offset(x: size * 0.34, y: size * 0.34)
            }
        }
    }

    @ViewBuilder
    private func presetRing(for frame: TitleFrameInfo) -> some View {
        let ringSize = size + 4
        let style = frame.effectStyle.lowercased()

        if !frame.isAnimated || style == "solid" || style == "gradient" {
            let colors = (style == "solid") ? [primaryColor, primaryColor] : [primaryColor, secondaryColor]
            Circle()
                .strokeBorder(
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 2.8
                )
                .frame(width: ringSize, height: ringSize)
        } else if style == "rainbow_spin" {
            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red],
                        center: .center,
                        angle: .degrees(spinDegrees)
                    ),
                    lineWidth: 3.2
                )
                .frame(width: ringSize, height: ringSize)
                .shadow(color: primaryColor.opacity(0.45), radius: 4)
        } else if style == "neon_pulse" {
            Circle()
                .strokeBorder(
                    LinearGradient(colors: [primaryColor, secondaryColor], startPoint: .top, endPoint: .bottom),
                    lineWidth: pulseActive ? 3.4 : 2.2
                )
                .frame(width: ringSize, height: ringSize)
                .shadow(color: primaryColor.opacity(pulseActive ? 0.85 : 0.35), radius: pulseActive ? 7 : 3)
        } else {
            // aurora_green / golden_shimmer / flame_orbit / cyber_frost
            Circle()
                .strokeBorder(
                    AngularGradient(
                        colors: [primaryColor, secondaryColor, .white.opacity(0.9), primaryColor],
                        center: .center,
                        angle: .degrees(spinDegrees)
                    ),
                    lineWidth: 3.1
                )
                .frame(width: ringSize, height: ringSize)
                .shadow(color: secondaryColor.opacity(pulseActive ? 0.7 : 0.35), radius: pulseActive ? 6 : 3)
        }
    }
}

/// Nhãn danh hiệu hiển thị cạnh tên người dùng trong Phòng Chat và BXH.
struct TitleBadgePillView: View {
    let frame: TitleFrameInfo
    var compact: Bool = true

    @State private var shimmerPhase: CGFloat = -0.5

    private var primaryColor: Color {
        Color(hexString: frame.primaryColor, fallback: TotoroxTheme.mintAccent)
    }

    private var secondaryColor: Color {
        Color(hexString: frame.secondaryColor, fallback: primaryColor)
    }

    private var textColor: Color {
        Color(hexString: frame.textColor, fallback: .white)
    }

    var body: some View {
        HStack(spacing: compact ? 3.5 : 5) {
            if !frame.badgeIcon.isEmpty {
                Image(systemName: frame.badgeIcon)
                    .font(.system(size: compact ? 9 : 11, weight: .bold))
            }
            Text(frame.name)
                .font(.system(size: compact ? 10 : 11.5, weight: .bold))
                .lineLimit(1)
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, compact ? 2.5 : 4)
        .background {
            ZStack {
                LinearGradient(
                    colors: frame.effectStyle == "solid"
                        ? [primaryColor, primaryColor]
                        : [primaryColor, secondaryColor],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if frame.isAnimated {
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.45), .clear],
                        startPoint: UnitPoint(x: shimmerPhase, y: 0),
                        endPoint: UnitPoint(x: shimmerPhase + 0.45, y: 1)
                    )
                }
            }
        }
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(frame.isAnimated ? 0.55 : 0.25), lineWidth: 0.7)
        )
        .onAppear {
            guard frame.isAnimated else { return }
            withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) {
                shimmerPhase = 1.2
            }
        }
    }
}

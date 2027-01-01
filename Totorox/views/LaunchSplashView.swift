import AVFoundation
import SwiftUI
import UIKit

/// Màn khởi động Splash dùng clip hoạt hình linh thú chính thức (`LaunchSplash.mp4`, 1080p 60fps, ~518 KB)
/// nối liền mạch từ `LaunchScreenBg` (#D6FCE8) kèm lớp hiệu ứng lung linh SwiftUI 60/120fps:
/// - Không có thanh điều khiển, không ngắt nhạc nền (`AVAudioSession.ambient`, muted).
/// - Lớp hạt sao & đom đóm pastel bay nhẹ ở viền (không che mặt linh thú).
/// - Đúng khoảnh khắc bé linh thú bắt gọn ngôi sao vàng (~1.85s): bung vòng sáng + 4 tia sao lấp lánh.
/// - Đúng lúc đáp xuống tạo logo (~2.25s): chữ `Totorox 4.0` + tagline trượt lên với ánh sáng quét nhẹ.
/// - Chạm bất kỳ đâu để bỏ qua ngay; tự giải phóng toàn bộ bộ nhớ AVPlayer ngay khi kết thúc.
struct LaunchSplashView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var onFinished: () -> Void

    // Khớp chính xác màu góc 4 phía của LaunchSplash.mp4 (#D6FCE8 = RGB 214, 252, 232)
    private static let splashCanvasColor = Color(red: 214.0 / 255.0, green: 252.0 / 255.0, blue: 232.0 / 255.0)
    private static let splashCanvasUIColor = UIColor(red: 214.0 / 255.0, green: 252.0 / 255.0, blue: 232.0 / 255.0, alpha: 1.0)
    // Tông xanh rừng khớp màu nét viền linh thú (#2E5C52) để chữ cực rõ & hài hòa trên nền pastel
    private static let inkPrimary = Color(red: 0.145, green: 0.310, blue: 0.275)
    private static let inkSecondary = Color(red: 0.245, green: 0.440, blue: 0.395)
    private static let starGold = Color(red: 1.00, green: 0.81, blue: 0.30)
    private static let mintGlow = Color(red: 0.357, green: 0.725, blue: 0.659)

    @State private var videoURL: URL? = Self.resolveSplashVideoURL()
    @State private var catchBloomVisible = false
    @State private var catchRingScale: CGFloat = 0.42
    @State private var catchRingOpacity: Double = 0.0
    @State private var titleVisible = false
    @State private var shimmerPhase: CGFloat = -1.2
    @State private var sparklePulse = false
    @State private var didFinish = false
    @State private var hasCompletedPlayback = false

    private var appDisplayVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "AppReleaseDisplayVersion") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "4.1.1"
    }

    private static func resolveSplashVideoURL() -> URL? {
        if let url = Bundle.main.url(forResource: "LaunchSplash", withExtension: "mp4") {
            return url
        }
        return Bundle.main.url(forResource: "LaunchSplash", withExtension: "mp4", subdirectory: "Resources")
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)

            ZStack {
                // 1. Nền đồng nhất #D6FCE8 trùng khớp 100% LaunchScreenBg và 4 góc video
                Self.splashCanvasColor
                    .ignoresSafeArea()

                // 2. Lớp Video hoạt hình 60fps (hoặc khung Logo tĩnh khi bật Giảm chuyển động / thiếu file)
                if !reduceMotion, let url = videoURL {
                    SplashVideoPlayerView(
                        url: url,
                        backgroundColor: Self.splashCanvasUIColor,
                        onEnded: {
                            handleVideoEnded()
                        },
                        onFailed: {
                            videoURL = nil
                            triggerFallbackFinish()
                        }
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                } else {
                    staticLogoFallback
                }

                // 3. Lớp bụi sao & ánh sáng pastel trôi nhẹ quanh khung hình (60/120fps Canvas)
                if !reduceMotion {
                    SplashStardustOverlay(
                        width: w,
                        height: h,
                        boosted: catchBloomVisible
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }

                // 4. Vòng hào quang & 4 tia sao lung linh đúng khoảnh khắc bé bắt được ngôi sao (~1.85s)
                if !reduceMotion {
                    ZStack {
                        // Hào quang vàng nắng ấm nhẹ quanh ngôi sao trước ngực linh thú
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Self.starGold.opacity(0.32),
                                        Color.white.opacity(0.24),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 8,
                                    endRadius: min(w, h) * 0.34
                                )
                            )
                            .frame(width: min(w, h) * 0.68, height: min(w, h) * 0.68)
                            .scaleEffect(catchBloomVisible ? (sparklePulse ? 1.06 : 0.96) : 0.55)
                            .opacity(catchBloomVisible ? 1 : 0)

                        // Sóng ánh sáng mảnh bung ra 1 nhịp khi bắt sao
                        Circle()
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Self.starGold.opacity(0.92),
                                        Color.white.opacity(0.95),
                                        Self.mintGlow.opacity(0.75)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 2.2
                            )
                            .frame(width: min(w, h) * 0.48, height: min(w, h) * 0.48)
                            .scaleEffect(catchRingScale)
                            .opacity(catchRingOpacity)

                        // 4 tia sao 4 cánh nhấp nháy ở 4 góc xung quanh bé linh thú (tránh che mặt)
                        sparkleNode(size: 18, color: Self.starGold, x: min(w, h) * 0.31, y: -min(w, h) * 0.25, invertPulse: false)
                        sparkleNode(size: 14, color: Self.mintGlow, x: -min(w, h) * 0.33, y: -min(w, h) * 0.19, invertPulse: true)
                        sparkleNode(size: 13, color: Color(red: 1.00, green: 0.54, blue: 0.44), x: min(w, h) * 0.34, y: min(w, h) * 0.15, invertPulse: true)
                        sparkleNode(size: 16, color: Self.starGold, x: -min(w, h) * 0.30, y: min(w, h) * 0.18, invertPulse: false)
                    }
                    .offset(y: -h * 0.01)
                    .allowsHitTesting(false)
                }

                // 5. Cụm thương hiệu Totorox 4.0 + tagline xuất hiện mượt ở vùng trống dưới linh thú
                VStack {
                    Spacer()

                    VStack(spacing: 7) {
                        HStack(spacing: 8) {
                            Text("Totorox")
                                .font(.system(size: 30, weight: .heavy, design: .rounded))
                                .foregroundStyle(Self.inkPrimary)
                                .overlay {
                                    if !reduceMotion {
                                        LinearGradient(
                                            colors: [
                                                .clear,
                                                Color.white.opacity(0.78),
                                                .clear
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        .frame(width: 44)
                                        .offset(x: shimmerPhase * 120)
                                        .mask(
                                            Text("Totorox")
                                                .font(.system(size: 30, weight: .heavy, design: .rounded))
                                        )
                                    }
                                }

                            Text(appDisplayVersion)
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(
                                    LinearGradient(
                                        colors: [Self.mintGlow, Color(red: 0.24, green: 0.62, blue: 0.56)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .clipShape(Capsule())
                                .shadow(color: Self.mintGlow.opacity(0.32), radius: 6, x: 0, y: 2)
                        }

                        Text(language.text("splash.tagline"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(Self.inkSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, max(geo.safeAreaInsets.bottom + 38, h * 0.095))
                    .offset(y: titleVisible ? 0 : (reduceMotion ? 0 : 14))
                    .opacity(titleVisible ? 1 : 0)
                }
                .allowsHitTesting(false)
            }
            .frame(width: w, height: h)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            completeIfNeeded()
        }
        .task {
            await runTimedOverlaySequence()
        }
    }

    private var staticLogoFallback: some View {
        AppLogo(size: 124)
            .overlay(
                RoundedRectangle(cornerRadius: 124 * 0.22, style: .continuous)
                    .stroke(Self.mintGlow.opacity(0.35), lineWidth: 1.5)
            )
            .shadow(color: Self.mintGlow.opacity(0.24), radius: 20, x: 0, y: 8)
            .offset(y: -24)
    }

    private func sparkleNode(size: CGFloat, color: Color, x: CGFloat, y: CGFloat, invertPulse: Bool) -> some View {
        let activeScale: CGFloat = (sparklePulse != invertPulse) ? 1.18 : 0.72
        let activeOpacity: Double = (sparklePulse != invertPulse) ? 0.96 : 0.50
        return Image(systemName: "sparkle")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
            .shadow(color: color.opacity(0.55), radius: 6, x: 0, y: 0)
            .scaleEffect(catchBloomVisible ? activeScale : 0.2)
            .opacity(catchBloomVisible ? activeOpacity : 0)
            .offset(x: x, y: y)
    }

    @MainActor
    private func runTimedOverlaySequence() async {
        if reduceMotion || videoURL == nil {
            titleVisible = true
            try? await Task.sleep(nanoseconds: 550_000_000)
            completeIfNeeded()
            return
        }

        // Nhịp 1.85s: đúng khoảnh khắc bé linh thú ôm gọn ngôi sao vàng giữa không trung
        try? await Task.sleep(nanoseconds: 1_850_000_000)
        guard !didFinish else { return }

        withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) {
            catchBloomVisible = true
        }
        withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
            sparklePulse = true
        }
        catchRingOpacity = 0.88
        withAnimation(.easeOut(duration: 0.62)) {
            catchRingScale = 1.48
            catchRingOpacity = 0.0
        }

        // Nhịp 2.25s: bé đáp xuống gọn ở giữa -> trượt cụm tên Totorox 4.0 + quét ánh sáng nhẹ
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !didFinish else { return }
        withAnimation(.spring(response: 0.46, dampingFraction: 0.80)) {
            titleVisible = true
        }

        try? await Task.sleep(nanoseconds: 220_000_000)
        guard !didFinish else { return }
        withAnimation(.easeInOut(duration: 0.85)) {
            shimmerPhase = 1.4
        }

        // Chốt an toàn: nếu vì lý do nào đó AVPlayer không bắn sự kiện kết thúc, tự vào app sau 4.4s
        try? await Task.sleep(nanoseconds: 1_950_000_000)
        completeIfNeeded()
    }

    private func handleVideoEnded() {
        guard !hasCompletedPlayback else { return }
        hasCompletedPlayback = true
        Task { @MainActor in
            // Dừng lại 0.35s ở khung logo hoàn chỉnh cuối cùng rồi tan mượt vào app
            try? await Task.sleep(nanoseconds: 350_000_000)
            completeIfNeeded()
        }
    }

    private func triggerFallbackFinish() {
        Task { @MainActor in
            titleVisible = true
            try? await Task.sleep(nanoseconds: 500_000_000)
            completeIfNeeded()
        }
    }

    private func completeIfNeeded() {
        guard !didFinish else { return }
        didFinish = true
        onFinished()
    }
}

// MARK: - Ambient Floating Stardust Overlay (Nhẹ GPU, 60/120fps, không che mặt nhân vật)

private struct SplashStardustOverlay: View {
    let width: CGFloat
    let height: CGFloat
    let boosted: Bool

    private struct Particle {
        let xRatio: Double
        let yRatio: Double
        let radius: CGFloat
        let speed: Double
        let phase: Double
        let driftX: CGFloat
        let isGold: Bool
    }

    private static let particles: [Particle] = [
        Particle(xRatio: 0.12, yRatio: 0.14, radius: 4.5, speed: 1.7, phase: 0.2, driftX: 6, isGold: true),
        Particle(xRatio: 0.86, yRatio: 0.16, radius: 5.5, speed: 1.4, phase: 1.1, driftX: -7, isGold: true),
        Particle(xRatio: 0.22, yRatio: 0.24, radius: 3.2, speed: 2.1, phase: 2.3, driftX: 5, isGold: false),
        Particle(xRatio: 0.78, yRatio: 0.28, radius: 3.8, speed: 1.9, phase: 0.8, driftX: -5, isGold: true),
        Particle(xRatio: 0.08, yRatio: 0.38, radius: 4.0, speed: 1.5, phase: 3.1, driftX: 4, isGold: false),
        Particle(xRatio: 0.91, yRatio: 0.42, radius: 5.0, speed: 1.6, phase: 2.7, driftX: -6, isGold: true),
        Particle(xRatio: 0.10, yRatio: 0.62, radius: 4.2, speed: 1.8, phase: 1.9, driftX: 6, isGold: true),
        Particle(xRatio: 0.88, yRatio: 0.64, radius: 3.6, speed: 2.0, phase: 0.5, driftX: -5, isGold: false),
        Particle(xRatio: 0.18, yRatio: 0.76, radius: 5.2, speed: 1.5, phase: 2.9, driftX: 7, isGold: true),
        Particle(xRatio: 0.82, yRatio: 0.74, radius: 4.6, speed: 1.7, phase: 1.4, driftX: -6, isGold: true),
        Particle(xRatio: 0.34, yRatio: 0.18, radius: 3.0, speed: 2.2, phase: 3.8, driftX: 4, isGold: false),
        Particle(xRatio: 0.68, yRatio: 0.20, radius: 3.4, speed: 1.8, phase: 4.4, driftX: -4, isGold: true),
        Particle(xRatio: 0.50, yRatio: 0.12, radius: 4.4, speed: 1.6, phase: 2.1, driftX: 5, isGold: true),
        Particle(xRatio: 0.28, yRatio: 0.82, radius: 3.5, speed: 1.9, phase: 0.9, driftX: 4, isGold: false),
        Particle(xRatio: 0.74, yRatio: 0.83, radius: 3.8, speed: 2.1, phase: 3.4, driftX: -5, isGold: true)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let baseBoost: Double = boosted ? 1.0 : 0.62
                for p in Self.particles {
                    let wave = sin(t * p.speed + p.phase)
                    let twinkle = 0.35 + 0.65 * ((wave + 1.0) * 0.5)
                    let x = size.width * p.xRatio + CGFloat(cos(t * 0.8 + p.phase)) * p.driftX
                    let y = size.height * p.yRatio + CGFloat(sin(t * 0.9 + p.phase)) * 8.0
                    let r = p.radius * CGFloat(0.85 + 0.30 * twinkle)
                    let alpha = twinkle * baseBoost * (p.isGold ? 0.72 : 0.85)
                    let color = p.isGold
                        ? Color(red: 1.00, green: 0.81, blue: 0.30).opacity(alpha)
                        : Color.white.opacity(alpha)

                    // Vẽ ngôi sao 4 cánh mảnh cho hạt lớn, chấm sáng mềm cho hạt nhỏ
                    if p.radius >= 4.2 {
                        var star = Path()
                        star.move(to: CGPoint(x: x, y: y - r * 1.45))
                        star.addQuadCurve(to: CGPoint(x: x + r * 1.45, y: y), control: CGPoint(x: x + r * 0.22, y: y - r * 0.22))
                        star.addQuadCurve(to: CGPoint(x: x, y: y + r * 1.45), control: CGPoint(x: x + r * 0.22, y: y + r * 0.22))
                        star.addQuadCurve(to: CGPoint(x: x - r * 1.45, y: y), control: CGPoint(x: x - r * 0.22, y: y + r * 0.22))
                        star.addQuadCurve(to: CGPoint(x: x, y: y - r * 1.45), control: CGPoint(x: x - r * 0.22, y: y - r * 0.22))
                        ctx.fill(star, with: .color(color))
                    } else {
                        let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                        ctx.fill(Path(ellipseIn: rect), with: .color(color))
                    }
                }
            }
        }
    }
}

// MARK: - Bare AVPlayerLayer View (Không thanh điều khiển, không cắt nhạc nền, tự dọn RAM)

private struct SplashVideoPlayerView: UIViewRepresentable {
    let url: URL
    let backgroundColor: UIColor
    let onEnded: () -> Void
    let onFailed: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onEnded: onEnded, onFailed: onFailed)
    }

    func makeUIView(context: Context) -> PlayerContainerView {
        // Không làm ngắt Spotify / Apple Music / YouTube Music của người dùng
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])

        let view = PlayerContainerView()
        view.backgroundColor = backgroundColor
        view.playerLayer.backgroundColor = backgroundColor.cgColor
        view.playerLayer.videoGravity = .resizeAspect

        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false
        player.preventsDisplaySleepDuringVideoPlayback = false

        view.playerLayer.player = player
        context.coordinator.attach(player: player, item: item)
        player.play()
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.backgroundColor = backgroundColor
        uiView.playerLayer.backgroundColor = backgroundColor.cgColor
    }

    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: Coordinator) {
        coordinator.cleanup()
        uiView.playerLayer.player = nil
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    final class Coordinator: NSObject {
        private let onEnded: () -> Void
        private let onFailed: () -> Void
        private var player: AVPlayer?
        private var endObserver: NSObjectProtocol?
        private var failObserver: NSObjectProtocol?
        private var statusObservation: NSKeyValueObservation?
        private var didNotify = false

        init(onEnded: @escaping () -> Void, onFailed: @escaping () -> Void) {
            self.onEnded = onEnded
            self.onFailed = onFailed
        }

        func attach(player: AVPlayer, item: AVPlayerItem) {
            self.player = player

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                self?.fireEnded()
            }

            failObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                self?.fireFailed()
            }

            statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
                if observed.status == .failed {
                    DispatchQueue.main.async {
                        self?.fireFailed()
                    }
                }
            }
        }

        private func fireEnded() {
            guard !didNotify else { return }
            didNotify = true
            onEnded()
        }

        private func fireFailed() {
            guard !didNotify else { return }
            didNotify = true
            onFailed()
        }

        func cleanup() {
            if let obs = endObserver {
                NotificationCenter.default.removeObserver(obs)
                endObserver = nil
            }
            if let obs = failObserver {
                NotificationCenter.default.removeObserver(obs)
                failObserver = nil
            }
            statusObservation?.invalidate()
            statusObservation = nil
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }

        deinit {
            cleanup()
        }
    }
}
